package dev.apksim.art;

import java.io.*;
import java.net.*;
import java.nio.ByteBuffer;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.*;
import static java.nio.ByteOrder.LITTLE_ENDIAN;
import static java.nio.charset.StandardCharsets.UTF_8;

/** A loopback adbd, without AUTH. Only services implemented by the guest are reachable. */
final class AdbServer implements AutoCloseable {
  private static final int CNXN = 0x4e584e43, OPEN = 0x4e45504f, OKAY = 0x59414b4f, WRTE = 0x45545257, CLSE = 0x45534c43;
  private static final int VERSION = 0x01000001, MAX = 65536;
  private final ServerSocket server;
  private final ArtEmulatorConsole console;
  private final Set<Socket> peers = ConcurrentHashMap.newKeySet();
  private volatile Vm vm;
  private final Control control;
  private final AdbSync storage;
  private final AdbJobs jobs = new AdbJobs();

  static AdbServer listen(int port, Vm vm, Control control) throws IOException {
    if (port < 0) return null;
    ServerSocket server = new ServerSocket(port, 4, InetAddress.getByName("127.0.0.1"));
    AdbServer adb = new AdbServer(server, null, vm, control);
    try {
      writePort(adb.port());
      daemon(adb::accept);
      System.err.println("[apksim] adb device on localhost:" + adb.port() + " (adb connect localhost:" + adb.port() + ")");
      return adb;
    } catch (IOException | RuntimeException e) {
      adb.close();
      throw e;
    }
  }

  /** {@code --adb emulator}: binds the first free pair (console N even, adb N + 1) in 5554-5585 and announces to adb. */
  static AdbServer listenEmulator(Vm vm, Control control) throws IOException {
    InetAddress lo = InetAddress.getByName("127.0.0.1");
    ServerSocket consoleSocket = null;
    ServerSocket adbSocket = null;
    for (int n = 5554; n <= 5584 && adbSocket == null; n += 2) {
      try {
        consoleSocket = new ServerSocket(n, 8, lo);
        adbSocket = new ServerSocket(n + 1, 4, lo);
      } catch (IOException e) {
        if (consoleSocket != null) consoleSocket.close();
        consoleSocket = null;
      }
    }
    if (adbSocket == null)
      throw new IOException("--adb emulator: no free port pair in 5554-5585 (each emulator and instance takes two)");
    AdbServer adb = new AdbServer(adbSocket, consoleSocket, vm, control);
    try {
      writePort(adb.port());
      adb.console.start();
      daemon(adb::accept);
      boolean told = ArtEmulatorConsole.announce(adb.port());
      int n = adb.console.port();
      System.err.println("[apksim] adb device on localhost:" + adb.port() + " (emulator-" + n + ": adb -s emulator-" + n
          + " shell|emu ...; console on localhost:" + n
          + (told ? "" : "; no adb server running: one started later lists it by itself") + ")");
      return adb;
    } catch (IOException | RuntimeException e) {
      adb.close();
      throw e;
    }
  }

  private static void writePort(int port) throws IOException {
    String state = System.getProperty("apksim.state");
    if (state == null) return;
    Path tmp = Files.createDirectories(Path.of(state, "tmp"));
    if (!Files.isDirectory(tmp, LinkOption.NOFOLLOW_LINKS)) throw new IOException("invalid adb directory");
    Path dir = tmp.resolve(Long.toString(ProcessHandle.current().pid()));
    if (!Files.isDirectory(dir, LinkOption.NOFOLLOW_LINKS)) Files.createDirectory(dir);
    dir.toFile().deleteOnExit();
    Path file = dir.resolve("adb.port");
    Files.deleteIfExists(file);
    Files.writeString(file, Integer.toString(port), StandardOpenOption.CREATE_NEW).toFile().deleteOnExit();
  }

  private AdbServer(ServerSocket server, ServerSocket consoleSocket, Vm vm, Control control) {
    this.vm = vm;
    storage = new AdbSync(vm);
    AdbListeners.enable(vm);
    this.control = control;
    this.server = server;
    this.console = consoleSocket == null ? null : new ArtEmulatorConsole(consoleSocket, server.getLocalPort(), () -> this.vm, control);
  }

  void attach(Vm next) {
    this.vm = next;
    storage.attach(next);
    AdbListeners.enable(next);
  }

  int port() { return server.getLocalPort(); }
  int consolePort() { return console == null ? -1 : console.port(); }

  private static void daemon(Runnable task) {
    Thread t = new Thread(task, "apksim-art-adb");
    t.setDaemon(true);
    t.start();
  }

  private void accept() {
    try {
      while (!server.isClosed()) {
        Socket socket = server.accept();
        if (peers.size() >= 4) { socket.close(); continue; }
        peers.add(socket);
        daemon(() -> {
          try (socket) {
            if (!server.isClosed()) new Connection(socket).run();
          } catch (IOException ignored) { // adb disconnected or sent a malformed packet
          } finally { peers.remove(socket); }
        });
      }
    } catch (IOException e) {
      if (!server.isClosed()) System.err.println("[apksim] adb: " + e);
    }
  }

  @Override public void close() throws IOException {
    jobs.close();
    if (console != null) try { console.close(); } catch (IOException ignored) {}
    server.close();
    for (Socket peer : peers) peer.close();
    try { AdbTests.of(vm).close(); }
    finally { storage.close(); }
  }

  private static int checksum(byte[] bytes, int off, int len) {
    int sum = 0;
    for (int i = off; i < off + len; i++) sum += bytes[i] & 255;
    return sum;
  }

  private final class Connection {
    final Socket socket;
    final Map<Integer, Stream> streams = new ConcurrentHashMap<>();
    final DataInputStream in;
    final OutputStream out;
    int version, limit, next;

    Connection(Socket socket) throws IOException {
      this.socket = socket;
      socket.setTcpNoDelay(true);
      socket.setSoTimeout(10000);
      in = new DataInputStream(new BufferedInputStream(socket.getInputStream()));
      out = socket.getOutputStream();
    }

    void run() throws IOException {
      ByteBuffer header = ByteBuffer.allocate(24).order(LITTLE_ENDIAN);
      try {
        while (true) {
          in.readFully(header.array());
          header.rewind();
          int cmd = header.getInt(), remote = header.getInt(), local = header.getInt();
          int len = header.getInt(), sum = header.getInt();
          if (len < 0 || len > MAX || header.getInt() != ~cmd) return;
          byte[] data = new byte[len];
          in.readFully(data);
          if (version != 0 && version < VERSION && checksum(data, 0, len) != sum) return;
          if (version == 0) {
            if (cmd != CNXN || remote < 0x01000000 || local < 4096) return;
            version = Math.min(VERSION, remote);
            limit = Math.min(MAX, local);
            String device = "apksim_" + (vm.framework.tv ? "tv" : "phone");
            byte[] banner = ("device::ro.product.name=apksim;ro.product.model=" + device + ";ro.product.device=" + device
                + ";features=shell_v2,fixed_push_mkdir,cmd").getBytes(UTF_8);
            send(CNXN, version, MAX, banner, 0, banner.length);
            socket.setSoTimeout(0); // adb keeps a transport connected between shell calls
          } else if (cmd == OPEN) {
            String service = new String(data, 0, len > 0 && data[len - 1] == 0 ? len - 1 : len, UTF_8);
            boolean forward = service.startsWith("tcp:") || service.startsWith("localabstract:");
            if (remote == 0 || streams.size() >= 8 || service.indexOf(0) >= 0
                || !(forward || service.startsWith("shell:") || service.startsWith("exec:") || service.equals("sync:")
                    || service.startsWith("shell,v2:") || service.startsWith("shell,v2,") && service.contains(":"))) {
              send(CLSE, 0, remote);
              continue;
            }
            // Connect synchronously only to the guest's in-memory listener. A full backlog is refused.
            Socket target;
            try { target = forward ? AdbListeners.forward(vm, service) : null; }
            catch (IOException unavailable) { send(CLSE, 0, remote); continue; }
            Stream s = new Stream(++next, remote, service, target);
            streams.put(s.local, s);
            send(OKAY, s.local, remote);
            daemon(() -> s.serve(service));
          } else {
            Stream s = streams.get(local);
            if (s == null || s.remote != remote && !(cmd == CLSE && remote == 0)) {
              if (cmd == WRTE) send(CLSE, 0, remote);
              continue;
            }
            switch (cmd) {
              case OKAY -> s.ack.offer(true);
              case WRTE -> {
                // Backpressure for sync and forwarded bytes. Watch for Ctrl-C (0x03) on shell_v2 streams.
                if (!s.readsInput || len == 0) {
                  if (s.v2 && hasCtrlC(data)) s.shell.cancel();
                  send(OKAY, local, remote);
                } else if (!s.incoming.offer(data)) return;
              }
              case CLSE -> s.finish();
              default -> { return; }
            }
          }
        }
      } finally { for (Stream s : streams.values()) s.stop(); }
    }

    private static boolean hasCtrlC(byte[] data) {
      int pos = 0;
      while (pos + 5 <= data.length) {
        int id = data[pos] & 0xff;
        int n = ByteBuffer.wrap(data, pos + 1, 4).order(LITTLE_ENDIAN).getInt();
        pos += 5;
        if (n < 0 || pos + n > data.length) break;
        if (id == 0) {
          for (int i = pos; i < pos + n; i++) if (data[i] == 0x03) return true;
        }
        pos += n;
      }
      return false;
    }

    void send(int cmd, int a, int b) throws IOException { send(cmd, a, b, null, 0, 0); }

    synchronized void send(int cmd, int a, int b, byte[] data, int off, int len) throws IOException {
      int sum = version < VERSION ? checksum(data, off, len) : 0;
      out.write(ByteBuffer.allocate(24).order(LITTLE_ENDIAN).putInt(cmd).putInt(a).putInt(b).putInt(len).putInt(sum).putInt(~cmd).array());
      if (len > 0) out.write(data, off, len);
    }

    final class Stream extends OutputStream {
      final int local, remote;
      final boolean sync, readsInput, v2;
      final AdbShell shell = new AdbShell(() -> vm, control, storage, jobs);
      final Socket target;
      final BlockingQueue<Boolean> ack = new ArrayBlockingQueue<>(1);
      final BlockingQueue<byte[]> incoming = new ArrayBlockingQueue<>(1);
      volatile boolean closed;

      Stream(int local, int remote, String service, Socket target) {
        this.local = local;
        this.remote = remote;
        sync = service.equals("sync:");
        v2 = service.startsWith("shell,v2");
        String cmd = service.indexOf(':') >= 0 ? service.substring(service.indexOf(':') + 1) : "";
        boolean perfettoStdin = cmd.startsWith("perfetto ") && (cmd.contains(" -c -") || cmd.contains(" --config -"));
        readsInput = sync || target != null || service.startsWith("exec:cmd package ") || service.startsWith("exec:pm install ")
            || (service.startsWith("exec:") && perfettoStdin)
            || ((service.startsWith("shell:") || v2) && perfettoStdin);
        this.target = target;
      }

      void stop() {
        closed = true;
        shell.cancel();
        ack.offer(false);
        incoming.offer(new byte[0]);
        if (target != null) try { target.close(); } catch (IOException ignored) {}
      }

      void finish() throws IOException {
        stop();
        if (streams.remove(local, this)) send(CLSE, local, remote);
      }

      @Override public void write(int b) throws IOException { write(new byte[]{(byte) b}); }

      @Override public void write(byte[] b, int off, int len) throws IOException {
        while (len > 0) {
          if (closed) throw new EOFException();
          int n = Math.min(len, limit);
          send(WRTE, local, remote, b, off, n);
          if (!Boolean.TRUE.equals(take(ack))) throw new EOFException();
          off += n;
          len -= n;
        }
      }

      <T> T take(BlockingQueue<T> queue) throws IOException {
        try { return queue.poll(60, TimeUnit.SECONDS); }
        catch (InterruptedException e) { throw new InterruptedIOException(); }
      }

      final InputStream input = new InputStream() {
        byte[] packet = new byte[0];
        int pos;
        @Override public int read() throws IOException {
          if (closed) return -1;
          if (pos == packet.length) {
            packet = take(incoming);
            if (packet == null || packet.length == 0) throw new EOFException();
            pos = 0;
            send(OKAY, local, remote);
          }
          return packet[pos++] & 255;
        }
        @Override public int read(byte[] b, int off, int len) throws IOException {
          if (len == 0) return 0;
          int first = read();
          if (first < 0) return -1;
          b[off] = (byte) first;
          int rest = Math.min(len - 1, packet.length - pos);
          System.arraycopy(packet, pos, b, off + 1, rest);
          pos += rest;
          return 1 + rest;
        }
      };

      // A stream has no half-close. Closing the target wakes a blocked read or write and stop()
      // releases the thread waiting on a queue. The connection reader never waits for guest I/O.
      void forward() throws IOException {
        daemon(() -> {
          try {
            OutputStream to = target.getOutputStream();
            while (!closed) {
              byte[] packet = incoming.take(); // no idle timeout
              if (packet.length == 0) break;
              to.write(packet);
              if (!closed) send(OKAY, local, remote);
            }
          } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
          catch (IOException ignored) { /* disconnected */ }
          finally { try { finish(); } catch (IOException ignored) {} }
        });
        InputStream from = target.getInputStream();
        byte[] buffer = new byte[limit];
        for (int n; (n = from.read(buffer)) >= 0;) write(buffer, 0, n);
      }

      void serve(String service) {
        try {
          if (closed) return;
          if (target != null) forward();
          else if (sync) storage.serve(input, this);
          else {
            boolean v2 = service.startsWith("shell,v2");
            byte[] answer;
            int status = 0;
            boolean said = true; // on standard output, else on standard error
            OutputStream stdout = v2 ? new OutputStream() {
              @Override public void write(int b) throws IOException { write(new byte[]{(byte) b}); }
              @Override public void write(byte[] data, int start, int count) throws IOException {
                Stream.this.write(ByteBuffer.allocate(5).order(LITTLE_ENDIAN).put((byte) 1).putInt(count).array());
                Stream.this.write(data, start, count);
              }
            } : this;
            InputStream streamIn = !readsInput ? null : !v2 ? input : new InputStream() {
              byte[] chunk = new byte[0];
              int pos;
              boolean eof;
              private boolean fill() throws IOException {
                while (!eof) {
                  int id = input.read();
                  if (id < 0) { eof = true; return false; }
                  byte[] hdr = input.readNBytes(4);
                  if (hdr.length < 4) { eof = true; return false; }
                  int len = ByteBuffer.wrap(hdr).order(LITTLE_ENDIAN).getInt();
                  byte[] payload = len > 0 ? input.readNBytes(len) : new byte[0];
                  if (id == 0 && payload.length > 0) { chunk = payload; pos = 0; return true; }
                  if (id == 4) { eof = true; return false; }
                }
                return false;
              }
              @Override public int read() throws IOException {
                if (pos >= chunk.length && !fill()) return -1;
                return chunk[pos++] & 255;
              }
              @Override public int read(byte[] b, int off, int len) throws IOException {
                if (len == 0) return 0;
                if (pos >= chunk.length && !fill()) return -1;
                int n = Math.min(len, chunk.length - pos);
                System.arraycopy(chunk, pos, b, off, n);
                pos += n;
                return n;
              }
            };
            try { answer = shell.run(service.substring(service.indexOf(':') + 1), streamIn, stdout); }
            catch (AdbTools.Exit e) {
              status = e.status;
              if (e.out != null && !e.out.isEmpty()) {
                byte[] outBytes = e.out.getBytes(UTF_8);
                if (v2) write(ByteBuffer.allocate(5).order(LITTLE_ENDIAN).put((byte) 1).putInt(outBytes.length).array());
                write(outBytes);
              }
              String errText = e.err != null ? e.err : (e.out == null ? "error: " + e.getMessage() + "\n" : null);
              if (errText != null && !errText.isEmpty()) {
                byte[] errBytes = errText.getBytes(UTF_8);
                if (v2) write(ByteBuffer.allocate(5).order(LITTLE_ENDIAN).put((byte) 2).putInt(errBytes.length).array());
                write(errBytes);
              }
              answer = new byte[0];
            } catch (IOException | IllegalArgumentException e) {
              status = 1;
              said = false;
              answer = ("error: " + e.getMessage() + "\n").getBytes(UTF_8);
            }
            if (v2 && answer.length > 0)
              write(ByteBuffer.allocate(5).order(LITTLE_ENDIAN).put((byte) (said ? 1 : 2)).putInt(answer.length).array());
            write(answer);
            if (v2) write(new byte[]{3, 1, 0, 0, 0, (byte) status});
          }
        } catch (IOException ignored) { // the peer closed the service
        } finally {
          try { finish(); } catch (IOException ignored) {}
          shell.sent();
        }
      }
    }
  }
}
