package dev.apksim;

import java.io.BufferedReader;
import java.io.FileDescriptor;
import java.io.IOException;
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
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import org.robolectric.shadows.ShadowParcelFileDescriptor;

public final class RightsCheck {
  private static final int AF_UNIX = 1;
  private static final int SOCK_STREAM = 1;
  private static final int SOCK_DGRAM = 2;
  private static final int SOL_SOCKET = 0xffff;
  private static final int SO_RCVBUF = 0x1002;
  private static final int SCM_RIGHTS = 1;
  private static final int F_GETFD = 1;
  private static final int F_GETFL = 3;
  private static final int F_SETFL = 4;
  private static final int FD_CLOEXEC = 1;
  private static final int O_NONBLOCK = 0x0004;

  private static final MethodHandle SOCKETPAIR;
  private static final MethodHandle PIPE;
  private static final MethodHandle CLOSE;
  private static final MethodHandle READ;
  private static final MethodHandle WRITE;
  private static final MethodHandle FCNTL_NOARG;
  private static final MethodHandle FCNTL_INT;
  private static final MethodHandle SENDMSG;
  private static final MethodHandle SETSOCKOPT;

  static {
    Linker linker = Linker.nativeLinker();
    SymbolLookup libc = linker.defaultLookup();
    SOCKETPAIR =
        linker.downcallHandle(
            libc.find("socketpair").orElseThrow(),
            FunctionDescriptor.of(
                ValueLayout.JAVA_INT,
                ValueLayout.JAVA_INT,
                ValueLayout.JAVA_INT,
                ValueLayout.JAVA_INT,
                ValueLayout.ADDRESS));
    PIPE =
        linker.downcallHandle(
            libc.find("pipe").orElseThrow(),
            FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.ADDRESS));
    CLOSE =
        linker.downcallHandle(
            libc.find("close").orElseThrow(),
            FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.JAVA_INT));
    READ =
        linker.downcallHandle(
            libc.find("read").orElseThrow(),
            FunctionDescriptor.of(
                ValueLayout.JAVA_LONG,
                ValueLayout.JAVA_INT,
                ValueLayout.ADDRESS,
                ValueLayout.JAVA_LONG));
    WRITE =
        linker.downcallHandle(
            libc.find("write").orElseThrow(),
            FunctionDescriptor.of(
                ValueLayout.JAVA_LONG,
                ValueLayout.JAVA_INT,
                ValueLayout.ADDRESS,
                ValueLayout.JAVA_LONG));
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
    SENDMSG =
        linker.downcallHandle(
            libc.find("sendmsg").orElseThrow(),
            FunctionDescriptor.of(
                ValueLayout.JAVA_LONG,
                ValueLayout.JAVA_INT,
                ValueLayout.ADDRESS,
                ValueLayout.JAVA_INT));
    SETSOCKOPT =
        linker.downcallHandle(
            libc.find("setsockopt").orElseThrow(),
            FunctionDescriptor.of(
                ValueLayout.JAVA_INT,
                ValueLayout.JAVA_INT,
                ValueLayout.JAVA_INT,
                ValueLayout.JAVA_INT,
                ValueLayout.ADDRESS,
                ValueLayout.JAVA_INT));
  }

  private RightsCheck() {}

  private static int[] socketpair(int type) {
    try (Arena arena = Arena.ofConfined()) {
      MemorySegment sv = arena.allocate(ValueLayout.JAVA_INT, 2);
      int rc = (int) SOCKETPAIR.invokeExact(AF_UNIX, type, 0, sv);
      if (rc != 0) {
        throw new AssertionError("socketpair failed: " + rc);
      }
      return new int[] {
        sv.getAtIndex(ValueLayout.JAVA_INT, 0), sv.getAtIndex(ValueLayout.JAVA_INT, 1)
      };
    } catch (Throwable t) {
      throw new AssertionError(t);
    }
  }

  private static void setRcvBuf(int sock, int bytes) {
    try (Arena arena = Arena.ofConfined()) {
      MemorySegment val = arena.allocate(ValueLayout.JAVA_INT);
      val.set(ValueLayout.JAVA_INT, 0, bytes);
      int rc = (int) SETSOCKOPT.invokeExact(sock, SOL_SOCKET, SO_RCVBUF, val, 4);
      if (rc != 0) {
        throw new AssertionError("setsockopt(SO_RCVBUF) failed: " + rc);
      }
    } catch (Throwable t) {
      throw new AssertionError(t);
    }
  }

  private static int[] osPipe() {
    try (Arena arena = Arena.ofConfined()) {
      MemorySegment fds = arena.allocate(ValueLayout.JAVA_INT, 2);
      int rc = (int) PIPE.invokeExact(fds);
      if (rc != 0) {
        throw new AssertionError("pipe failed: " + rc);
      }
      return new int[] {
        fds.getAtIndex(ValueLayout.JAVA_INT, 0), fds.getAtIndex(ValueLayout.JAVA_INT, 1)
      };
    } catch (Throwable t) {
      throw new AssertionError(t);
    }
  }

  private static void closeFd(int fd) {
    if (fd < 0) {
      return;
    }
    try {
      int rc = (int) CLOSE.invokeExact(fd);
      if (rc != 0) {
        throw new AssertionError("close(" + fd + ") failed: " + rc);
      }
    } catch (Throwable t) {
      throw new AssertionError(t);
    }
  }

  private static void closeQuietly(int fd) {
    if (fd < 0) {
      return;
    }
    try {
      int ignored = (int) CLOSE.invokeExact(fd);
    } catch (Throwable ignored) {
    }
  }

  private static int getFdFlags(int fd) {
    try {
      return (int) FCNTL_NOARG.invokeExact(fd, F_GETFD);
    } catch (Throwable t) {
      throw new AssertionError(t);
    }
  }

  private static int countOpenFds() {
    int count = 0;
    for (int fd = 0; fd < 1024; fd++) {
      if (getFdFlags(fd) >= 0) {
        count++;
      }
    }
    return count;
  }

  private static void writeBytes(int fd, byte[] data) {
    try (Arena arena = Arena.ofConfined()) {
      MemorySegment buf = arena.allocate(Math.max(data.length, 1));
      MemorySegment.copy(data, 0, buf, ValueLayout.JAVA_BYTE, 0, data.length);
      long n = (long) WRITE.invokeExact(fd, buf, (long) data.length);
      if (n != data.length) {
        throw new AssertionError("short write: " + n);
      }
    } catch (Throwable t) {
      throw new AssertionError(t);
    }
  }

  private static byte[] readAllUntilEof(int fd) {
    try (Arena arena = Arena.ofConfined()) {
      MemorySegment buf = arena.allocate(256);
      java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
      while (true) {
        long n = (long) READ.invokeExact(fd, buf, 256L);
        if (n == 0) {
          return out.toByteArray();
        }
        if (n < 0) {
          throw new AssertionError("read failed on fd " + fd + ": " + n);
        }
        byte[] chunk = new byte[(int) n];
        MemorySegment.copy(buf, ValueLayout.JAVA_BYTE, 0, chunk, 0, (int) n);
        out.write(chunk);
      }
    } catch (Throwable t) {
      throw new AssertionError(t);
    }
  }

  private static void assertPipeAtEof(int readFd) {
    try (Arena arena = Arena.ofConfined()) {
      int fl = (int) FCNTL_NOARG.invokeExact(readFd, F_GETFL);
      if (fl < 0 || (int) FCNTL_INT.invokeExact(readFd, F_SETFL, fl | O_NONBLOCK) != 0) {
        throw new AssertionError("fcntl(O_NONBLOCK) failed on fd " + readFd);
      }
      MemorySegment buf = arena.allocate(16);
      long n = (long) READ.invokeExact(readFd, buf, 16L);
      if (n < 0) {
        throw new AssertionError("pipe write-end is still open (FD leaked) for readFd=" + readFd);
      }
      if (n != 0) {
        throw new AssertionError("expected immediate EOF, got " + n + " bytes");
      }
    } catch (AssertionError e) {
      throw e;
    } catch (Throwable t) {
      throw new AssertionError(t);
    }
  }

  /** Raw sendmsg helper for crafting malformed, truncated, oversized, or multi-FD datagrams. */
  private static void rawSendMsg(int sock, byte[] payload, int[] fds) {
    try (Arena arena = Arena.ofConfined()) {
      MemorySegment dataSeg = arena.allocate(Math.max(payload.length, 1), 4);
      if (payload.length > 0) {
        MemorySegment.copy(payload, 0, dataSeg, ValueLayout.JAVA_BYTE, 0, payload.length);
      }
      // Darwin arm64 struct iovec: { void *iov_base (0); size_t iov_len (8); } = 16 bytes
      MemorySegment iov = arena.allocate(16, 8);
      iov.set(ValueLayout.ADDRESS, 0, dataSeg);
      iov.set(ValueLayout.JAVA_LONG, 8, payload.length);

      // Darwin arm64 struct msghdr: 48 bytes
      MemorySegment msg = arena.allocate(48, 8);
      msg.fill((byte) 0);
      msg.set(ValueLayout.ADDRESS, 16, iov);
      msg.set(ValueLayout.JAVA_INT, 24, 1);

      if (fds != null && fds.length > 0) {
        // Darwin arm64 struct cmsghdr: { socklen_t cmsg_len (0); int level (4); int type (8); data (12) }
        int cmsgLen = 12 + fds.length * 4;
        MemorySegment ctrl = arena.allocate(cmsgLen, 8);
        ctrl.fill((byte) 0);
        ctrl.set(ValueLayout.JAVA_INT, 0, cmsgLen);
        ctrl.set(ValueLayout.JAVA_INT, 4, SOL_SOCKET);
        ctrl.set(ValueLayout.JAVA_INT, 8, SCM_RIGHTS);
        for (int i = 0; i < fds.length; i++) {
          ctrl.set(ValueLayout.JAVA_INT, 12L + (long) i * 4L, fds[i]);
        }
        msg.set(ValueLayout.ADDRESS, 32, ctrl);
        msg.set(ValueLayout.JAVA_INT, 40, cmsgLen);
      }

      long sent = (long) SENDMSG.invokeExact(sock, msg, 0);
      if (sent != payload.length) {
        throw new AssertionError("rawSendMsg failed: " + sent);
      }
    } catch (Throwable t) {
      throw new AssertionError(t);
    }
  }

  private static byte[] tagBytes(int tag) {
    // Little-endian on arm64 macOS
    return new byte[] {
      (byte) tag, (byte) (tag >>> 8), (byte) (tag >>> 16), (byte) (tag >>> 24)
    };
  }

  @SuppressWarnings("unchecked")
  private static Map<Integer, RandomAccessFile> transitMap() throws Exception {
    Field f = ShadowParcelFileDescriptor.class.getDeclaredField("filesInTransitById");
    f.setAccessible(true);
    return (Map<Integer, RandomAccessFile>) f.get(null);
  }

  private static RandomAccessFile takeTransitFile(int id) throws Exception {
    RandomAccessFile raf = transitMap().remove(id);
    if (raf == null) {
      throw new AssertionError("missing transit RandomAccessFile for id " + id);
    }
    return raf;
  }

  @FunctionalInterface
  private interface ThrowingAction {
    void run() throws Exception;
  }

  private static void expectIoFailure(ThrowingAction action, String label) {
    try {
      action.run();
      throw new AssertionError("expected IOException for " + label);
    } catch (IOException expected) {
    } catch (Exception e) {
      throw new AssertionError("unexpected exception for " + label, e);
    }
  }

  private static void primeRuntimeClasses() throws Exception {
    transitMap();
    int[] warmupPipe = osPipe();
    FileDescriptor warmFd = Descriptors.owning(warmupPipe[0]);
    Descriptors.close(warmFd);
    closeFd(warmupPipe[1]);
  }

  private static void runChildSender() throws Exception {
    Rights.ensureLoaded();
    primeRuntimeClasses();
    int pipe0 = Integer.getInteger("apksim.experimental.androidWebView.pipe0", -1);
    if (pipe0 < 0) {
      throw new AssertionError("missing apksim.experimental.androidWebView.pipe0");
    }
    Path tmp = Files.createTempFile("rights-xproc-", ".bin");
    RandomAccessFile unlinked = new RandomAccessFile(tmp.toFile(), "rw");
    Files.delete(tmp);
    int baseline = countOpenFds();

    unlinked.write("parent-msg:".getBytes(StandardCharsets.UTF_8));
    int[] p = osPipe();
    int rfd = p[0];
    int wfd = p[1];

    Rights.channels.put(4321, pipe0);
    int tagFile = Rights.send(4321, Descriptors.number(unlinked.getFD()));
    int tagPipe = Rights.send(4321, wfd);
    closeFd(wfd);

    System.out.println(tagFile + " " + tagPipe);
    System.out.flush();

    String pipeMsg = new String(readAllUntilEof(rfd), StandardCharsets.UTF_8);
    closeFd(rfd);
    if (!"pipe-ok".equals(pipeMsg)) {
      throw new AssertionError("unexpected pipe message: " + pipeMsg);
    }

    unlinked.seek(0);
    byte[] all = new byte[(int) unlinked.length()];
    unlinked.readFully(all);
    String combined = new String(all, StandardCharsets.UTF_8);
    if (!"parent-msg:child-shared-write".equals(combined)) {
      throw new AssertionError("unexpected shared file contents: " + combined);
    }
    int after = countOpenFds();
    if (after != baseline) {
      throw new AssertionError("sender leaked FDs: before=" + baseline + " after=" + after);
    }
    unlinked.close();
  }

  private static void runChildReceiver() throws Exception {
    Rights.ensureLoaded();
    primeRuntimeClasses();
    BufferedReader reader = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
    String line = reader.readLine();
    if (line == null) {
      throw new AssertionError("missing tags from sender");
    }
    String[] parts = line.trim().split("\\s+");
    int tagFile = Integer.parseInt(parts[0]);
    int tagPipe = Integer.parseInt(parts[1]);

    int baseline = countOpenFds();
    int fileTransitId = Rights.receive(tagFile);
    try (RandomAccessFile sharedFile = takeTransitFile(fileTransitId)) {
      long len = sharedFile.length();
      sharedFile.seek(0);
      byte[] head = new byte[(int) len];
      sharedFile.readFully(head);
      String prefix = new String(head, StandardCharsets.UTF_8);
      if (!"parent-msg:".equals(prefix)) {
        throw new AssertionError("unexpected prefix in child: " + prefix);
      }
      sharedFile.seek(len);
      sharedFile.write("child-shared-write".getBytes(StandardCharsets.UTF_8));
    }

    int pipeTransitId = Rights.receive(tagPipe);
    try (RandomAccessFile pipeOut = takeTransitFile(pipeTransitId)) {
      writeBytes(
          Descriptors.number(pipeOut.getFD()), "pipe-ok".getBytes(StandardCharsets.UTF_8));
    }

    int after = countOpenFds();
    if (after != baseline) {
      throw new AssertionError("receiver leaked FDs: before=" + baseline + " after=" + after);
    }
  }

  private static void checkCrossProcess(String dylibPath) throws Exception {
    String javaBin = Path.of(System.getProperty("java.home"), "bin", "java").toString();
    String cp = System.getProperty("java.class.path");
    String py =
        """
        import socket, subprocess, sys
        java_bin, cp, dylib = sys.argv[1], sys.argv[2], sys.argv[3]
        s0, s1 = socket.socketpair(socket.AF_UNIX, socket.SOCK_DGRAM)
        base = [
            java_bin,
            "--add-opens=java.base/java.io=ALL-UNNAMED",
            "--add-opens=java.base/sun.nio.ch=ALL-UNNAMED",
            "--enable-native-access=ALL-UNNAMED",
            f"-Dapksim.experimental.androidWebView.rights={dylib}",
            "-cp",
            cp,
        ]
        sender = subprocess.Popen(
            [*base, f"-Dapksim.experimental.androidWebView.pipe0={s0.fileno()}", "dev.apksim.RightsCheck", "--child-sender"],
            pass_fds=(s0.fileno(),),
            stdout=subprocess.PIPE,
        )
        recv = subprocess.Popen(
            [*base, f"-Dapksim.experimental.androidWebView.pipe={s1.fileno()}", "dev.apksim.RightsCheck", "--child-receiver"],
            pass_fds=(s1.fileno(),),
            stdin=sender.stdout,
        )
        sender.stdout.close()
        s0.close()
        s1.close()
        rc_recv = recv.wait(timeout=15)
        rc_send = sender.wait(timeout=15)
        if rc_recv != 0 or rc_send != 0:
            raise SystemExit(f"child failed: sender={rc_send} receiver={rc_recv}")
        """;
    Process proc = new ProcessBuilder("python3", "-c", py, javaBin, cp, dylibPath).inheritIO().start();
    if (!proc.waitFor(20, TimeUnit.SECONDS)) {
      proc.destroyForcibly();
      throw new AssertionError("cross-process check timed out");
    }
    if (proc.exitValue() != 0) {
      throw new AssertionError("cross-process check exited with " + proc.exitValue());
    }
  }

  public static void main(String[] args) throws Exception {
    if (args.length == 1 && "--child-sender".equals(args[0])) {
      runChildSender();
      return;
    }
    if (args.length == 1 && "--child-receiver".equals(args[0])) {
      runChildReceiver();
      return;
    }
    if (args.length != 1) {
      throw new IllegalArgumentException("Usage: RightsCheck <absolute-path-to-librights.dylib>");
    }
    String dylibPath = Path.of(args[0]).toAbsolutePath().toString();

    // 1. Pre-load apksim.experimental.androidWebView.rights validation (missing, empty, relative, nonexistent)
    System.clearProperty("apksim.experimental.androidWebView.rights");
    expectIoFailure(() -> Rights.send(1, 0), "missing apksim.experimental.androidWebView.rights on send");
    expectIoFailure(() -> Rights.receive(1), "missing apksim.experimental.androidWebView.rights on receive");
    System.setProperty("apksim.experimental.androidWebView.rights", "");
    expectIoFailure(Rights::ensureLoaded, "empty apksim.experimental.androidWebView.rights");
    System.setProperty("apksim.experimental.androidWebView.rights", "relative/librights.dylib");
    expectIoFailure(Rights::ensureLoaded, "relative apksim.experimental.androidWebView.rights");
    System.setProperty("apksim.experimental.androidWebView.rights", dylibPath + ".nonexistent");
    expectIoFailure(Rights::ensureLoaded, "nonexistent apksim.experimental.androidWebView.rights");

    // Load the built JNI library and reject subsequent path mutation
    System.setProperty("apksim.experimental.androidWebView.rights", dylibPath);
    Rights.ensureLoaded();
    System.setProperty("apksim.experimental.androidWebView.rights", dylibPath + ".other");
    expectIoFailure(Rights::ensureLoaded, "mutated apksim.experimental.androidWebView.rights after load");
    System.setProperty("apksim.experimental.androidWebView.rights", dylibPath);
    Rights.ensureLoaded();

    // Prime Descriptors & ShadowParcelFileDescriptor static state before measuring FD baseline
    primeRuntimeClasses();

    int baselineFds = countOpenFds();

    // 2. Argument & socket validation
    Rights.channels.clear();
    System.clearProperty("apksim.experimental.androidWebView.pipe");
    expectIoFailure(() -> Rights.send(9999, 0), "unregistered peer");
    expectIoFailure(() -> Rights.receive(1), "missing apksim.experimental.androidWebView.pipe");
    System.setProperty("apksim.experimental.androidWebView.pipe", "-1");
    expectIoFailure(() -> Rights.receive(1), "negative apksim.experimental.androidWebView.pipe");

    int[] pair = socketpair(SOCK_DGRAM);
    try {
      Rights.channels.put(100, pair[0]);
      long t0 = System.nanoTime();
      expectIoFailure(() -> Rights.send(100, -1), "negative fd on send");
      if (TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - t0) > 500) {
        throw new AssertionError("negative fd on send blocked unexpectedly");
      }
      if (Rights.pass(-1, pair[0], 1) >= 0 || Rights.pass(-1, -1, 1) >= 0) {
        throw new AssertionError("negative socket should fail");
      }
      int[] streamPair = socketpair(SOCK_STREAM);
      try {
        if (Rights.pass(streamPair[0], pair[0], 1) >= 0
            || Rights.pass(streamPair[1], -1, 1) >= 0) {
          throw new AssertionError("SOCK_STREAM socket must be rejected");
        }
      } finally {
        closeFd(streamPair[0]);
        closeFd(streamPair[1]);
      }

      // 3. Direct pass FD_CLOEXEC check and normal Rights.send / Rights.receive lifecycle
      int[] p1 = osPipe();
      if (Rights.pass(pair[0], p1[1], 77) < 0) {
        throw new AssertionError("direct pass send failed");
      }
      closeFd(p1[1]);
      int rawRecv = Rights.pass(pair[1], -1, 77);
      if (rawRecv < 0) {
        throw new AssertionError("direct pass recv failed: " + rawRecv);
      }
      if ((getFdFlags(rawRecv) & FD_CLOEXEC) == 0) {
        closeFd(rawRecv);
        closeFd(p1[0]);
        throw new AssertionError("received fd missing FD_CLOEXEC");
      }
      closeFd(rawRecv);
      assertPipeAtEof(p1[0]);
      closeFd(p1[0]);

      // 4. Tag mismatch immediately rejects and closes received FD
      System.setProperty("apksim.experimental.androidWebView.pipe", Integer.toString(pair[1]));
      int[] pMismatch = osPipe();
      int sentTag = Rights.send(100, pMismatch[1]);
      closeFd(pMismatch[1]);
      long mismatchStart = System.nanoTime();
      expectIoFailure(() -> Rights.receive(sentTag + 1), "tag mismatch");
      if (TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - mismatchStart) > 500) {
        throw new AssertionError("tag mismatch blocked unexpectedly");
      }
      assertPipeAtEof(pMismatch[0]);
      closeFd(pMismatch[0]);

      // 5. Malformed, truncated, oversized, cmsg-less, and multi-FD messages reclaim all FDs
      // (a) No SCM_RIGHTS control message
      rawSendMsg(pair[0], tagBytes(501), null);
      expectIoFailure(() -> Rights.receive(501), "missing SCM_RIGHTS");

      // (b) Truncated payloads (0, 2, 3 bytes) with valid SCM_RIGHTS FD
      for (int len : new int[] {0, 2, 3}) {
        int[] pTrunc = osPipe();
        byte[] shortPayload = new byte[len];
        rawSendMsg(pair[0], shortPayload, new int[] {pTrunc[1]});
        closeFd(pTrunc[1]);
        expectIoFailure(() -> Rights.receive(0), "truncated payload len=" + len);
        assertPipeAtEof(pTrunc[0]);
        closeFd(pTrunc[0]);
      }

      // (c) Oversized payloads (5 and 16 bytes) with valid SCM_RIGHTS FD
      for (int len : new int[] {5, 16}) {
        int[] pOver = osPipe();
        byte[] longPayload = new byte[len];
        System.arraycopy(tagBytes(502), 0, longPayload, 0, 4);
        rawSendMsg(pair[0], longPayload, new int[] {pOver[1]});
        closeFd(pOver[1]);
        expectIoFailure(() -> Rights.receive(502), "oversized payload len=" + len);
        assertPipeAtEof(pOver[0]);
        closeFd(pOver[0]);
      }

      // (d) Multi-FD SCM_RIGHTS (2 FDs within cmsg buffer, and 12 FDs triggering MSG_CTRUNC)
      for (int fdCount : new int[] {2, 12}) {
        int[] readEnds = new int[fdCount];
        int[] writeEnds = new int[fdCount];
        for (int i = 0; i < fdCount; i++) {
          int[] ends = osPipe();
          readEnds[i] = ends[0];
          writeEnds[i] = ends[1];
        }
        rawSendMsg(pair[0], tagBytes(503), writeEnds);
        for (int w : writeEnds) {
          closeFd(w);
        }
        expectIoFailure(() -> Rights.receive(503), "multi-FD SCM_RIGHTS count=" + fdCount);
        for (int r : readEnds) {
          assertPipeAtEof(r);
          closeFd(r);
        }
      }

      // 6a. Default 4 KB AF_UNIX SOCK_DGRAM receive buffer overflow fails cleanly (-ENOBUFS)
      // without hanging or leaking FDs once queued messages are drained.
      List<int[]> queuedBeforeOverflow = new ArrayList<>();
      boolean sawOverflow = false;
      for (int i = 0; i < 64; i++) {
        int[] ends = osPipe();
        long s0 = System.nanoTime();
        try {
          int t = Rights.send(100, ends[1]);
          closeFd(ends[1]);
          queuedBeforeOverflow.add(new int[] {t, ends[0]});
        } catch (IOException overflow) {
          closeFd(ends[1]);
          assertPipeAtEof(ends[0]);
          closeFd(ends[0]);
          if (TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - s0) > 500) {
            throw new AssertionError("ENOBUFS overflow blocked unexpectedly");
          }
          sawOverflow = true;
          break;
        }
      }
      if (!sawOverflow) {
        throw new AssertionError("expected default 4 KB AF_UNIX SOCK_DGRAM buffer to hit ENOBUFS");
      }
      for (int[] entry : queuedBeforeOverflow) {
        int transitId = Rights.receive(entry[0]);
        takeTransitFile(transitId).close();
        assertPipeAtEof(entry[1]);
        closeFd(entry[1]);
      }

      // 6b. Concurrent Rights.send on one channel + ordered Rights.receive (with 64 KB SO_RCVBUF)
      setRcvBuf(pair[1], 65536);
      int workers = 8;
      int perWorker = 4;
      int total = workers * perWorker;
      ConcurrentHashMap<Integer, Integer> tagToReadFd = new ConcurrentHashMap<>();
      ConcurrentHashMap<Integer, String> tagToToken = new ConcurrentHashMap<>();
      ExecutorService pool = Executors.newFixedThreadPool(workers);
      try {
        List<Future<?>> futures = new ArrayList<>();
        for (int w = 0; w < workers; w++) {
          final int workerId = w;
          futures.add(
              pool.submit(
                  () -> {
                    for (int k = 0; k < perWorker; k++) {
                      int[] ends = osPipe();
                      String token = "w" + workerId + "-k" + k;
                      int tag;
                      try {
                        tag = Rights.send(100, ends[1]);
                      } finally {
                        closeFd(ends[1]);
                      }
                      tagToReadFd.put(tag, ends[0]);
                      tagToToken.put(tag, token);
                    }
                    return null;
                  }));
        }
        for (Future<?> f : futures) {
          f.get(10, TimeUnit.SECONDS);
        }
      } finally {
        pool.shutdownNow();
      }
      if (tagToReadFd.size() != total) {
        throw new AssertionError("duplicate tags generated: " + tagToReadFd.size());
      }
      List<Integer> sortedTags = new ArrayList<>(tagToReadFd.keySet());
      Collections.sort(sortedTags);
      for (int tag : sortedTags) {
        int transitId = Rights.receive(tag);
        String token = tagToToken.get(tag);
        try (RandomAccessFile out = takeTransitFile(transitId)) {
          writeBytes(Descriptors.number(out.getFD()), token.getBytes(StandardCharsets.UTF_8));
        }
        int rfd = tagToReadFd.get(tag);
        String got = new String(readAllUntilEof(rfd), StandardCharsets.UTF_8);
        closeFd(rfd);
        if (!token.equals(got)) {
          throw new AssertionError("concurrent payload mismatch for tag " + tag + ": " + got);
        }
      }

      // 7. Concurrent Rights.send across multiple independent peer channels
      int[][] multiPairs = new int[4][];
      ExecutorService multiPool = Executors.newFixedThreadPool(4);
      try {
        for (int i = 0; i < 4; i++) {
          multiPairs[i] = socketpair(SOCK_DGRAM);
          Rights.channels.put(200 + i, multiPairs[i][0]);
        }
        List<Future<int[]>> multiFutures = new ArrayList<>();
        for (int i = 0; i < 4; i++) {
          final int idx = i;
          multiFutures.add(
              multiPool.submit(
                  () -> {
                    int[] ends = osPipe();
                    int tag;
                    try {
                      tag = Rights.send(200 + idx, ends[1]);
                    } finally {
                      closeFd(ends[1]);
                    }
                    return new int[] {idx, tag, ends[0]};
                  }));
        }
        for (Future<int[]> f : multiFutures) {
          int[] res = f.get(10, TimeUnit.SECONDS);
          System.setProperty("apksim.experimental.androidWebView.pipe", Integer.toString(multiPairs[res[0]][1]));
          int transitId = Rights.receive(res[1]);
          try (RandomAccessFile out = takeTransitFile(transitId)) {
            writeBytes(Descriptors.number(out.getFD()), "ok".getBytes(StandardCharsets.UTF_8));
          }
          String got = new String(readAllUntilEof(res[2]), StandardCharsets.UTF_8);
          closeFd(res[2]);
          if (!"ok".equals(got)) {
            throw new AssertionError("multi-channel transfer failed");
          }
        }
      } finally {
        multiPool.shutdownNow();
        for (int i = 0; i < 4; i++) {
          Rights.channels.remove(200 + i);
          if (multiPairs[i] != null) {
            closeQuietly(multiPairs[i][0]);
            closeQuietly(multiPairs[i][1]);
          }
        }
      }

      // 8. Out-of-order receive rejects mismatched head datagram without leaking either FD
      System.setProperty("apksim.experimental.androidWebView.pipe", Integer.toString(pair[1]));
      int[] pA = osPipe();
      int[] pB = osPipe();
      int tagA = Rights.send(100, pA[1]);
      int tagB = Rights.send(100, pB[1]);
      closeFd(pA[1]);
      closeFd(pB[1]);
      // Requesting tagB while tagA is at the head drops and closes pA[1] immediately
      expectIoFailure(() -> Rights.receive(tagB), "out-of-order first receive");
      assertPipeAtEof(pA[0]);
      closeFd(pA[0]);
      // Requesting tagA next encounters tagB, drops and closes pB[1] immediately without hanging
      expectIoFailure(() -> Rights.receive(tagA), "out-of-order second receive");
      assertPipeAtEof(pB[0]);
      closeFd(pB[0]);

      // 9. Receive timeout on empty socket is bounded (~2s) and leaks nothing
      long timeoutStart = System.nanoTime();
      expectIoFailure(() -> Rights.receive(999999), "empty socket receive timeout");
      long elapsedMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - timeoutStart);
      if (elapsedMs < 1500 || elapsedMs > 6000) {
        throw new AssertionError("unexpected receive timeout duration: " + elapsedMs + " ms");
      }

      // 10. Closed peer end fails send immediately without hanging or leaking
      closeFd(pair[1]);
      pair[1] = -1;
      int[] pClosed = osPipe();
      try {
        long closedStart = System.nanoTime();
        expectIoFailure(() -> Rights.send(100, pClosed[1]), "send to closed peer");
        if (TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - closedStart) > 500) {
          throw new AssertionError("send to closed peer blocked unexpectedly");
        }
      } finally {
        closeFd(pClosed[0]);
        closeFd(pClosed[1]);
      }
    } finally {
      Rights.channels.clear();
      System.clearProperty("apksim.experimental.androidWebView.pipe");
      closeQuietly(pair[0]);
      closeQuietly(pair[1]);
    }

    if (!transitMap().isEmpty()) {
      throw new AssertionError("filesInTransitById not empty: " + transitMap().size());
    }
    int finalFds = countOpenFds();
    if (finalFds != baselineFds) {
      throw new AssertionError("FD leak detected: baseline=" + baselineFds + " final=" + finalFds);
    }

    // 11. Real cross-process socketpair + pass_fds transfer and shared writes
    checkCrossProcess(dylibPath);
  }
}
