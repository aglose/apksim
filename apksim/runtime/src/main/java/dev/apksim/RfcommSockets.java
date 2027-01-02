package dev.apksim;

import java.io.BufferedReader;
import java.io.Closeable;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.PrintWriter;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.atomic.AtomicLong;

/**
 * Serial (RFCOMM) sockets to {@link ClassicDevices}' devices: a headset's own control channel, a serial port. A socket
 * connects when the device is connected and has the service's UUID, and otherwise fails with a device's IOException.
 * What the app writes is told to `rfcommwatch` connections, `rfcomm write SOCKET ADDR UUID HEX`, and
 * `bluetooth rfcomm send ADDR HEX` is what the app reads; so a script or a program plays the device. Both engines use
 * it, so it needs only the JDK.
 */
public final class RfcommSockets {
  private static final String USAGE = "usage: bluetooth rfcomm [send ADDR[#SOCKET] HEX | close ADDR[#SOCKET]]";
  /** Lines, and characters in them, that wait for a program that does not read. */
  private static final int QUEUE_MAX = 10_000;
  private static final long CHARS_MAX = 16 << 20;
  /** The longest run of bytes in one line. */
  private static final int WRITE_MAX = 1 << 16;

  private final ClassicDevices devices;
  private final Map<Integer, Socket> open = new LinkedHashMap<>();  // guarded by itself
  private int nextId = 1;
  private final List<Watcher> watchers = new CopyOnWriteArrayList<>();

  RfcommSockets(ClassicDevices devices) {
    this.devices = devices;
  }

  /** What the app has: BluetoothSocket's calls, but for their permission. */
  public final class Socket {
    public final String address;
    private final UUID uuid;
    /** Whether a read after the end is -1, as for an app that targets Android 17, and not an IOException. */
    private final boolean endIsMinusOne;
    // Guarded by this.
    private int id;  // 0: never connected
    private boolean closed;  // by the app
    private boolean over;  // by either side
    private final ArrayDeque<byte[]> sent = new ArrayDeque<>();  // by the device, and the app has not read it yet
    private int read;  // of the first

    private Socket(String address, UUID uuid, boolean endIsMinusOne) {
      this.address = address;
      this.uuid = Objects.requireNonNull(uuid);
      this.endIsMinusOne = endIsMinusOne;
    }

    private String named() {
      return id + " " + address + " " + uuid;
    }

    public void connect() throws IOException {
      synchronized (open) {  // with the check: a device that goes meanwhile finds the socket, or there is none
        synchronized (this) {
          if (closed) throw new IOException("socket closed");
          if (id != 0) throw new IOException("already connected");
          if (devices.offers(address, uuid)) id = nextId++;
        }
        if (id == 0) {
          tell("refused " + address + " " + uuid);
          throw new IOException("read failed, socket might closed or timeout, read ret: -1");
        }
        open.put(id, this);
        tell("open " + named());
      }
    }

    /** As on a device, true until the app closes it, also after the link's end. */
    public synchronized boolean isConnected() {
      return id != 0 && !closed;
    }

    public void close() {
      synchronized (this) {
        closed = true;
      }
      end(this, true);
    }

    private synchronized void send(byte[] value) {
      if (value.length > 0) sent.add(value);
      notifyAll();
    }

    /** What the device sent before can still be read, unless DISCARD; a read of more fails. */
    private synchronized void ended(boolean discard) {
      over = true;
      if (discard) sent.clear();
      notifyAll();
    }

    private void connected() throws IOException {
      if (id == 0) throw new IOException("socket not connected");
    }

    private synchronized int available() throws IOException {
      connected();
      int n = -read;
      for (byte[] b : sent) n += b.length;
      return Math.max(0, n);
    }

    private synchronized int read(byte[] to, int at, int count) throws IOException {
      Objects.checkFromIndexSize(at, count, to.length);
      connected();
      if (count == 0) return 0;
      while (sent.isEmpty()) {
        if (over) {
          if (endIsMinusOne) return -1;
          throw new IOException("bt socket closed, read return: -1");
        }
        try {
          wait();
        } catch (InterruptedException e) {
          Thread.currentThread().interrupt();
          throw new IOException("interrupted");
        }
      }
      byte[] first = sent.peek();
      int n = Math.min(count, first.length - read);
      System.arraycopy(first, read, to, at, n);
      read += n;
      if (read == first.length) {
        sent.poll();
        read = 0;
      }
      return n;
    }

    private synchronized void write(byte[] b, int off, int len) throws IOException {
      Objects.checkFromIndexSize(off, len, b.length);
      connected();
      if (over) throw new IOException("Broken pipe");
      for (int end = off + len; off < end; off += WRITE_MAX) {
        if (!watchers.isEmpty()) tell("write " + named() + " " + HexFormat.of().formatHex(b, off, Math.min(end, off + WRITE_MAX)));
      }
    }

    public InputStream input() {
      return new InputStream() {
        @Override
        public int read() throws IOException {
          byte[] one = new byte[1];
          return Socket.this.read(one, 0, 1) == 1 ? one[0] & 0xff : -1;
        }

        @Override
        public int read(byte[] b, int off, int len) throws IOException {
          return Socket.this.read(b, off, len);
        }

        @Override
        public int available() throws IOException {
          return Socket.this.available();
        }

        @Override
        public void close() {
          Socket.this.close();
        }
      };
    }

    public OutputStream output() {
      return new OutputStream() {
        @Override
        public void write(int b) throws IOException {
          Socket.this.write(new byte[] {(byte) b}, 0, 1);
        }

        @Override
        public void write(byte[] b, int off, int len) throws IOException {
          Socket.this.write(b, off, len);
        }

        @Override
        public void close() {
          Socket.this.close();
        }
      };
    }
  }

  /** A new socket for the app, not connected. */
  public Socket socket(String address, UUID uuid, boolean endIsMinusOne) {
    return new Socket(address, uuid, endIsMinusOne);
  }

  // ---------------------------------------------------------------- the device's side

  void reset() {
    for (Socket s : all()) end(s, true);
  }

  private List<Socket> all() {
    synchronized (open) {
      return new ArrayList<>(open.values());
    }
  }

  /** The device of ADDRESS is gone. */
  void gone(String address) {
    for (Socket s : all()) if (s.address.equals(address)) end(s, true);
  }

  private void end(Socket s, boolean discard) {
    s.ended(discard);
    synchronized (open) {
      if (open.remove(s.id, s)) tell("close " + s.named());
    }
  }

  /** bluetooth rfcomm [send ADDR[#SOCKET] HEX | close ADDR[#SOCKET]] */
  String command(String[] a) {
    if (a.length == 2) {
      List<Socket> l = all();
      StringBuilder b = new StringBuilder(l.size() + (l.size() == 1 ? " socket" : " sockets"));
      for (Socket s : l) b.append("; ").append(s.named());
      return b.toString();
    }
    if (!(a[2].equals("send") && a.length == 5 || a[2].equals("close") && a.length == 4)) return Answers.failed(USAGE);
    String[] to = a[3].split("#", 2);
    if (to.length > 1 && !to[1].matches("[0-9]{1,9}")) return Answers.failed("error: not a socket's number: " + to[1]);
    Socket socket = null;  // the newest one open
    for (Socket s : all()) {
      if (s.address.equals(to[0].toUpperCase(Locale.ROOT)) && (to.length < 2 || s.id == Integer.parseInt(to[1]))) socket = s;
    }
    if (socket == null) return Answers.failed("error: the app has no open RFCOMM socket to " + a[3]);
    if (a[2].equals("close")) {
      end(socket, false);
      return "ok (socket " + socket.id + ")";
    }
    byte[] value;
    try {
      value = HexFormat.of().parseHex(a[4]);
    } catch (IllegalArgumentException e) {
      return Answers.failed("error: not hex: " + a[4]);
    }
    socket.send(value);
    return "ok (socket " + socket.id + ")";
  }

  // ---------------------------------------------------------------- rfcommwatch

  private static final class Watcher {
    final LinkedBlockingQueue<String> lines = new LinkedBlockingQueue<>();
    final Closeable connection;
    final AtomicLong chars = new AtomicLong();
    volatile boolean late;

    Watcher(Closeable connection) {
      this.connection = connection;
    }
  }

  /** Ends every connection: the app is another one now. */
  public void hangUp() {
    for (Watcher w : watchers) {
      try {
        w.connection.close();
      } catch (IOException e) {
        // it has ended
      }
    }
    reset();
  }

  private void tell(String event) {
    for (Watcher w : watchers) {
      if (w.lines.size() < QUEUE_MAX && w.chars.get() < CHARS_MAX) {
        w.chars.addAndGet(event.length());
        w.lines.add(event);
      }
      else w.late = true;
    }
  }

  /**
   * `rfcommwatch`: the connection gets a line for what happens on the sockets, those open now first: `rfcomm open SOCKET
   * ADDR UUID`, `rfcomm write SOCKET ADDR UUID HEX`, `rfcomm close SOCKET ADDR UUID`, and `rfcomm refused ADDR UUID` for a
   * connect() that failed. Until the program closes it.
   */
  public void serve(Closeable connection, BufferedReader in, PrintWriter out) {
    Watcher me = new Watcher(connection);
    synchronized (open) {
      for (Socket s : open.values()) {
        String event = "open " + s.named();
        me.chars.addAndGet(event.length());
        me.lines.add(event);
      }
      watchers.add(me);
    }
    out.println("ok rfcommwatch");
    // On a thread of its own, so that the app does not wait for a program to read.
    Thread teller = new Thread(() -> {
      try {
        while (!out.checkError()) {
          String event = me.lines.take();
          out.println("rfcomm " + event);
          me.chars.addAndGet(-event.length());
          if (me.late && me.lines.isEmpty()) {
            me.late = false;
            out.println("error: rfcommwatch: some lines are lost, as too many waited to be read");
          }
        }
      } catch (InterruptedException e) {
        // the connection ended
      }
    }, "apksim-rfcommwatch");
    teller.setDaemon(true);
    teller.start();
    try {
      while (in.readLine() != null) {
        // nothing is asked on it
      }
    } catch (IOException e) {
      // the program went away
    } finally {
      watchers.remove(me);
      teller.interrupt();
    }
  }
}
