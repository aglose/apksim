package dev.apksim;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.EOFException;
import java.io.IOException;
import java.io.Closeable;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.StandardProtocolFamily;
import java.net.UnixDomainSocketAddress;
import java.nio.channels.Channels;
import java.nio.channels.ServerSocketChannel;
import java.nio.channels.SocketChannel;
import java.nio.file.Files;
import java.nio.file.Path;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.ArrayDeque;
import java.util.Collections;
import java.util.Deque;
import java.util.HashMap;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * The connections under the binder calls between two JVMs, which {@link RemoteBinders} (the default engine) and the ART
 * engine's ArtBinders share: an endpoint on loopback, its key, who is at the other end, and calls and their answers in
 * frames. It knows nothing of Android: B is an engine's binder object, and a call's Parcel is bytes here.
 *
 * <p>An endpoint is open to anything on loopback, so a connection first sends the endpoint's key (64 random bits); one
 * without it is closed before anything else is read from it. Nothing here starts a thread or a socket before the first
 * use of an endpoint.
 */
public abstract class BinderLink<B> implements AutoCloseable {
  private static final int TX = 1, REPLY = 2, RECEIVED = 3, WITH_STREAMS = 4;
  // A request and a reply in opposite directions can share a transaction number.
  private record Transfer(int type, int tx) {}
  /** How a call went, in an {@link Answer}. */
  public static final int OK = 0, FAILED = 1, NO_HANDLE = 2, EXCEPTION = 3;
  /** The largest frame read: past it the connection is closed (a stray client's bytes, not a transaction). */
  public static final int MAX_FRAME = 16 << 20;
  /** The longest text, two bytes a character, that a frame holds with what goes with it. */
  public static final int MAX_TEXT = (MAX_FRAME - (64 << 10)) / 2;
  /** IBinder.FLAG_ONEWAY. */
  public static final int ONEWAY = 1;
  /** In place of a uid as a connection opens: it carries a stream's bytes, not calls. */
  private static final int STREAM = -1;

  /** One side of a connection: its uid, pid and package. */
  public record Caller(int uid, int pid, String pkg) {
    void write(DataOutputStream o) throws IOException {
      o.writeInt(uid);
      o.writeInt(pid);
      o.writeUTF(pkg);
    }
  }

  /** Encodes a frame payload inside the connection's output lock, so side-channel descriptors stay in wire order. */
  @FunctionalInterface
  public interface PayloadWriter {
    byte[] write() throws IOException;
  }

  /** Frame payload prepared on the connection's single reader thread, with an optional cleanup if discarded. */
  public record Received(byte[] data, Runnable discard) {}

  /** A reply carrying streams is closed after decoding, even if its caller discards it. */
  public record Answer(int status, byte[] data, Runnable release, PayloadWriter writer) implements AutoCloseable {
    public Answer(int status, byte[] data) { this(status, data, null, null); }
    public Answer(int status, byte[] data, Runnable release) { this(status, data, release, null); }
    public Answer(int status, PayloadWriter writer, Runnable release) { this(status, null, release, writer); }
    @Override public void close() { if (release != null) release.run(); }
  }

  private static final Answer GONE = new Answer(NO_HANDLE, null);

  private final long key = new SecureRandom().nextLong();
  private final boolean nested;
  private Closeable server;
  private int endpointId;
  private final Path localDir;
  private Path socketFile;
  private volatile boolean closed;
  private final Map<Integer, B> exported = new ConcurrentHashMap<>();
  private final Map<B, Integer> handles = new IdentityHashMap<>();
  private final AtomicInteger nextHandle = new AtomicInteger(1);
  /** Connections by the endpoint port they reach (made here to call out). */
  private final Map<Integer, Conn> out = new ConcurrentHashMap<>();
  private final Set<Conn> accepted = Collections.newSetFromMap(new ConcurrentHashMap<>());
  /** Runs the calls that arrive, as a device's binder threads do. */
  public final ExecutorService pool = Executors.newCachedThreadPool(r -> daemon(r, "apksim-binder"));

  /**
   * NESTED: a call that comes back to a process while a thread of it waits for the call it belongs to runs on that
   * thread, as the binder driver has it, so a monitor that thread holds is no deadlock. Both ends must agree.
   */
  protected BinderLink(boolean nested) { this(nested, null); }

  /** For a sandbox that forbids even loopback. All of this launch's JVMs inherit the same private directory. */
  protected BinderLink(boolean nested, Path localDir) {
    this.nested = nested;
    this.localDir = localDir;
  }

  /** One duplex connection. Use independent read and write locks even on JDKs where Channels shares a blocking lock. */
  public static final class Wire implements Closeable {
    private final Socket tcp;
    private final SocketChannel unix;

    private Wire(Socket tcp) throws IOException {
      this.tcp = tcp;
      unix = null;
      try {
        tcp.setTcpNoDelay(true);
      } catch (IOException e) {
        tcp.close();
        throw e;
      }
    }

    private Wire(SocketChannel unix) {
      this.unix = unix;
      tcp = null;
    }

    public InputStream getInputStream() throws IOException {
      return tcp != null ? tcp.getInputStream() : Channels.newInputStream(unix);
    }

    public OutputStream getOutputStream() throws IOException {
      if (tcp != null) return tcp.getOutputStream();
      return new OutputStream() {
        @Override public void write(int b) throws IOException { write(new byte[] {(byte) b}); }
        @Override public void write(byte[] bytes, int start, int length) throws IOException {
          ByteBuffer buffer = ByteBuffer.wrap(bytes, start, length);
          while (buffer.hasRemaining()) unix.write(buffer);
        }
      };
    }

    @Override public void close() throws IOException {
      if (tcp != null) tcp.close();
      else unix.close();
    }
  }

  private Wire dial(int id) throws IOException {
    if (localDir == null) return new Wire(new Socket(InetAddress.getLoopbackAddress(), id));
    return new Wire(SocketChannel.open(UnixDomainSocketAddress.of(localDir.resolve(Integer.toString(id)))));
  }

  /** This process, as the other end of a connection is told. */
  protected abstract Caller self();
  /** Someone at the other end of a connection said who it is. */
  protected void met(Caller c) {}
  /** Runs a call on one of this process's binders. DATA in the answer is not sent for a one-way call. */
  protected abstract Answer serve(B binder, int handle, int code, int flags, byte[] payload, Caller who);
  /** Variant with the connection's outgoing peer port (-1 for accepted connections). */
  protected Answer serve(B binder, int handle, int code, int flags, byte[] payload, Caller who, int peerPort) {
    return serve(binder, handle, code, flags, payload, who);
  }
  /**
   * Called on the connection's single reader thread right after a frame's bytes arrive, before
   * dispatch to worker threads. Subclasses that receive side-channel descriptors drain them here.
   * {@code peerPort} is the outgoing endpoint port (&gt;= 0) or -1 on an accepted connection.
   */
  protected Received received(byte[] payload, int peerPort, Caller peer) throws IOException {
    return new Received(payload, null);
  }
  /** The endpoint at PORT is gone. */
  protected abstract void died(int port);
  /** A connection for the stream TOKEN, which the implementation closes. */
  protected void stream(long token, Wire s, DataInputStream in) throws IOException {
    throw new IOException("no streams here");
  }

  private static Thread daemon(Runnable r, String name) {
    Thread t = new Thread(r, name);
    t.setDaemon(true);
    return t;
  }

  /** This process's endpoint port, starting it if needed. */
  public final synchronized int port() throws IOException {
    if (closed) throw new IOException("closed");
    if (server == null) {
      ServerSocket tcp = localDir == null ? new ServerSocket(0, 50, InetAddress.getLoopbackAddress()) : null;
      ServerSocketChannel unix = null;
      if (tcp != null) {
        server = tcp;
        endpointId = tcp.getLocalPort();
      } else {
        // A dead child can leave a socket behind. Never reuse or unlink an existing endpoint.
        endpointId = new SecureRandom().nextInt(Integer.MAX_VALUE - 1) + 1;
        Path file = localDir.resolve(Integer.toString(endpointId));
        unix = ServerSocketChannel.open(StandardProtocolFamily.UNIX);
        try {
          unix.bind(UnixDomainSocketAddress.of(file), 50);
        } catch (IOException | RuntimeException e) {
          unix.close();
          throw e;
        }
        socketFile = file;
        server = unix;
      }
      ServerSocketChannel listener = unix;
      daemon(() -> {
        while (true) {
          try {
            Wire c = tcp != null ? new Wire(tcp.accept()) : new Wire(listener.accept());
            try {
              pool.execute(() -> admit(c));
            } catch (RejectedExecutionException e) {
              c.close();
              return;
            }
          } catch (IOException e) {
            return;
          }
        }
      }, "apksim-binder-accept").start();
    }
    return endpointId;
  }

  public final long key() { return key; }

  /** This process's endpoint as others reach it: "PORT:KEY". */
  public final String endpoint() throws IOException { return port() + ":" + Long.toHexString(key); }

  /** A connection from another process, once it has sent this endpoint's key; any other is closed. */
  private void admit(Wire c) {
    // Unix channels lack SO_TIMEOUT. Only abort a connection still waiting for the handshake.
    AtomicBoolean pending = new AtomicBoolean(c.tcp == null);
    try {
      if (c.tcp != null) c.tcp.setSoTimeout(5000);
      else CompletableFuture.delayedExecutor(5, TimeUnit.SECONDS).execute(() -> {
        if (pending.getAndSet(false)) try { c.close(); } catch (IOException ignored) {}
      });
      DataInputStream in = new DataInputStream(c.getInputStream());
      if (!MessageDigest.isEqual(longBytes(in.readLong()), longBytes(key))) throw new IOException("wrong key");
      int uid = in.readInt();
      if (uid == STREAM) {
        long token = in.readLong();
        pending.set(false);
        if (c.tcp != null) c.tcp.setSoTimeout(0);
        stream(token, c, in);
        return;
      }
      Caller who = new Caller(uid, in.readInt(), in.readUTF());
      pending.set(false);
      met(who);
      if (c.tcp != null) c.tcp.setSoTimeout(0);
      Conn conn = new Conn(c, -1, 0);
      conn.peer = who;
      accepted.add(conn);
      if (closed) conn.close();
      else conn.start();
    } catch (IOException | RuntimeException e) {
      try {
        c.close();
      } catch (IOException ignored) {
        // Closed.
      }
    }
  }

  private static byte[] longBytes(long v) { return ByteBuffer.allocate(8).putLong(v).array(); }

  /** The handle another process reaches a binder of this one by. */
  public final int export(B b) throws IOException {
    port();
    synchronized (handles) {
      Integer h = handles.get(b);
      if (h != null) return h;
      int n = nextHandle.getAndIncrement();
      handles.put(b, n);
      exported.put(n, b);
      return n;
    }
  }

  /** The binder of this process that a reference names, or null for another process's. */
  public final B own(int port, long key, int handle) throws IOException {
    return key == this.key && port == port() ? exported.get(handle) : null;
  }

  /** Connects to an endpoint, if this process has not yet: from then on {@link #died} tells its end. */
  public final void connect(int port, long key) throws IOException { reach(port, key); }

  /** Calls a binder of another process. An IOException: that process is gone. */
  public final Answer call(int port, long key, int handle, int code, int flags, byte[] payload)
      throws IOException, InterruptedException {
    return call(port, key, handle, code, flags, payload, null);
  }

  /** RELEASE drops unclaimed streams after delivery (also one-way), or when this connection dies. */
  public final Answer call(int port, long key, int handle, int code, int flags, byte[] payload, Runnable release)
      throws IOException, InterruptedException {
    Conn conn;
    try { conn = reach(port, key); }
    catch (Throwable t) {
      if (release != null) release.run();
      throw t;
    }
    return conn.call(handle, code, flags, payload, null, release);
  }

  /** Encodes the payload inside the connection's write lock so side-channel descriptors stay in wire order. */
  public final Answer call(int port, long key, int handle, int code, int flags, PayloadWriter writer)
      throws IOException, InterruptedException {
    return reach(port, key).call(handle, code, flags, null, writer, null);
  }

  /** A connection of its own for the bytes of the stream that PORT's process knows as TOKEN. */
  public final Wire openStream(int port, long key, long token) throws IOException {
    Wire s = dial(port);
    try {
      s.getOutputStream().write(ByteBuffer.allocate(20).putLong(key).putInt(STREAM).putLong(token).array());
      return s;
    } catch (IOException e) {
      s.close();
      throw e;
    }
  }

  private Conn reach(int port, long key) throws IOException {
    Conn c = out.get(port);
    if (c != null && !c.closed) return c;
    synchronized (out) {
      c = out.get(port);
      if (c != null && !c.closed) return c;
      if (closed) throw new IOException("closed");
      Wire s = dial(port);
      try {
        c = new Conn(s, port, key);
      } catch (IOException e) {
        s.close();
        throw e;
      }
      out.put(port, c);
      if (closed) { // close() may have taken its snapshot while we were dialing
        c.close();
        throw new IOException("closed");
      }
      c.start();
      return c;
    }
  }

  /** Ends every connection. The default engine's link lives as long as its JVM. */
  @Override public void close() {
    synchronized (this) {
      closed = true;
      if (server != null) {
        try {
          server.close();
          if (socketFile != null) Files.deleteIfExists(socketFile);
        } catch (IOException ignored) {
          // Closed.
        }
      }
    }
    for (Conn c : List.copyOf(out.values())) c.close();
    for (Conn c : List.copyOf(accepted)) c.close();
    pool.shutdown();
  }

  // ---------------------------------------------------------------- calls that come back

  /** A thread that waits for an answer. It gets that, or first the calls the other side makes to answer. */
  private static final class Waiter {
    final LinkedBlockingQueue<Object> inbox = new LinkedBlockingQueue<>();
    final long chain;
    Waiter(long chain) { this.chain = chain; }
  }

  /** The call the current thread runs or makes on behalf of, across processes. */
  private final ThreadLocal<Long> chain = new ThreadLocal<>();
  private final Map<Long, Deque<Waiter>> chains = new HashMap<>();
  private final SecureRandom random = new SecureRandom();

  /** Gives TASK to the thread that waits within CHAIN, if one does. */
  private boolean handBack(long id, Runnable task) {
    if (id == 0) return false;
    synchronized (chains) {
      Deque<Waiter> waiting = chains.get(id);
      return waiting != null && waiting.peek().inbox.add(task);
    }
  }

  private Waiter enter() {
    if (!nested) return new Waiter(0);
    Long id = chain.get();
    Waiter w = new Waiter(id != null ? id : random.nextLong() | 1);
    synchronized (chains) { chains.computeIfAbsent(w.chain, k -> new ArrayDeque<>()).push(w); }
    return w;
  }

  private void leave(Waiter w) {
    if (!nested) return;
    synchronized (chains) {
      Deque<Waiter> waiting = chains.get(w.chain);
      waiting.remove(w);
      if (waiting.isEmpty()) chains.remove(w.chain);
    }
    // The process it called ended, and with it the answer, while another still calls back.
    for (Object left; (left = w.inbox.poll()) != null; ) if (left instanceof Runnable task) pool.execute(task);
  }

  /** Engines with short-lived guests may guard entry, including one-way and handed-back calls. */
  protected void dispatch(Runnable task) { task.run(); }

  private void within(long id, Runnable task) {
    Long before = chain.get();
    if (id != 0) chain.set(id);
    else chain.remove();
    try {
      dispatch(task);
    } finally {
      if (before != null) chain.set(before);
      else chain.remove();
    }
  }

  // ---------------------------------------------------------------- a connection

  /** One connection: calls and replies in both directions, framed; one reader thread. */
  private final class Conn {
    final Wire socket;
    final int port;  // the endpoint it reaches, or -1 for one accepted here
    final DataOutputStream os;
    final DataInputStream is;
    final Map<Integer, Waiter> waiting = new ConcurrentHashMap<>();
    final Map<Transfer, Runnable> transfers = new ConcurrentHashMap<>();
    final AtomicInteger nextTx = new AtomicInteger(1);
    /** One-way calls run one at a time, in the order they came, as a device runs them per binder node. */
    final ExecutorService oneway = Executors.newSingleThreadExecutor(r -> daemon(r, "apksim-binder-oneway"));
    volatile boolean closed;
    /** Who is at the other end: their calls run with this identity. */
    volatile Caller peer;

    /** KEY: the endpoint's key, sent first on a connection made here (0 for one accepted here, already admitted). */
    Conn(Wire s, int port, long key) throws IOException {
      this.socket = s;
      this.port = port;
      os = new DataOutputStream(new BufferedOutputStream(s.getOutputStream(), 1 << 16));
      is = new DataInputStream(new BufferedInputStream(s.getInputStream(), 1 << 16));
      // A connection made here opens with the key and who this is; one accepted here answers with who this is (the
      // other side reads it before anything else, in read).
      if (port >= 0) os.writeLong(key);
      self().write(os);
      os.flush();
    }

    void start() { daemon(this::read, "apksim-binder-reader").start(); }

    void send(int type, int tx, int a, int b, int c, long chain, byte[] payload) throws IOException {
      synchronized (os) {
        if (closed) throw new IOException("closed");
        writeFrame(type, tx, a, b, c, chain, payload);
      }
    }

    private void writeFrame(int type, int tx, int a, int b, int c, long chain, byte[] payload) throws IOException {
      os.writeByte(type);
      os.writeInt(tx);
      os.writeInt(a);
      os.writeInt(b);
      os.writeInt(c);
      if (nested) os.writeLong(chain);
      os.writeInt(payload.length);
      os.write(payload);
      os.flush();
    }

    // Stream sockets are separate from this connection. Keep unclaimed ends alive until the peer
    // has finished decoding the frame, not just until it has read the frame's bytes.
    private void transfer(int type, int tx, int a, int b, int c, long chain, byte[] payload, PayloadWriter writer, Runnable release)
        throws IOException {
      if (release != null && writer == null) transfers.put(new Transfer(type, tx), release);
      try {
        if (writer == null) {
          if (closed) throw new IOException("closed");
          send(release == null ? type : type | WITH_STREAMS, tx, a, b, c, chain, payload);
        } else {
          synchronized (os) {
            if (closed) throw new IOException("closed");
            byte[] bytes = writer.write();
            writeFrame(type, tx, a, b, c, chain, bytes == null ? new byte[0] : bytes);
          }
        }
      } catch (IOException e) {
        if (release != null && writer == null) release(new Transfer(type, tx));
        close();
        throw e;
      } finally {
        if (release != null && writer != null) release.run();
      }
    }

    private void release(Transfer key) {
      Runnable drop = transfers.remove(key);
      if (drop != null) drop.run();
    }

    private void received(int type, int tx) {
      try { send(RECEIVED, tx, type, 0, 0, 0, new byte[0]); }
      catch (IOException e) { close(); }
    }

    private static Runnable combine(Runnable a, Runnable b) {
      if (a == null) return b;
      if (b == null) return a;
      return () -> {
        try { a.run(); } finally { b.run(); }
      };
    }

    private void read() {
      try {
        if (peer == null) {
          Caller c = new Caller(is.readInt(), is.readInt(), is.readUTF());
          met(c);
          peer = c;
        }
        while (true) {
          int type = is.readByte();
          int tx = is.readInt(), a = is.readInt(), b = is.readInt(), c = is.readInt();
          long id = nested ? is.readLong() : 0;
          int length = is.readInt();
          if (length < 0 || length > MAX_FRAME) throw new IOException("a frame of " + length + " bytes");
          byte[] payload = new byte[length];
          is.readFully(payload);
          if (type == RECEIVED) {
            release(new Transfer(a, tx));
          } else if (type == REPLY || type == (REPLY | WITH_STREAMS)) {
            Received rec = payload.length == 0 ? new Received(payload, null) : BinderLink.this.received(payload, port, peer);
            Waiter w = waiting.remove(tx);
            Runnable ack = type == REPLY ? null : () -> received(REPLY, tx);
            Answer answer = new Answer(a, rec.data(), combine(rec.discard(), ack));
            if (w != null) w.inbox.add(answer);
            else answer.close();
          } else if (type == TX || type == (TX | WITH_STREAMS)) {
            Received rec = payload.length == 0 ? new Received(payload, null) : BinderLink.this.received(payload, port, peer);
            Runnable call = () -> within(id, () -> {
              try { answer(tx, a, b, c, rec); }
              finally { if (type != TX) received(TX, tx); }
            });
            try {
              if ((c & ONEWAY) != 0) oneway.execute(call);
              else if (!handBack(id, call)) pool.execute(call);
            } catch (RejectedExecutionException e) {
              if (rec.discard() != null) rec.discard().run();
              if (type != TX) received(TX, tx);
            }
          } else throw new IOException("unknown binder frame type");
        }
      } catch (IOException | RuntimeException | OutOfMemoryError e) {
        close();  // (a waiting call is then told its other side is gone, not left waiting)
      }
    }

    private void answer(int tx, int handle, int code, int flags, Received rec) {
      B b = exported.get(handle);
      Answer answer;
      if (b == null) {
        if (rec.discard() != null) rec.discard().run();
        answer = GONE;
      } else {
        answer = serve(b, handle, code, flags, rec.data(), peer, port);
      }
      if ((flags & ONEWAY) != 0) {
        answer.close();
        return;
      }
      try {
        if (answer.writer != null) {
          try {
            synchronized (os) {
              if (closed) throw new IOException("closed");
              byte[] bytes;
              int status = answer.status;
              try {
                bytes = answer.writer.write();
              } catch (IOException e) {
                throw e;
              } catch (Throwable e) {
                System.err.println("[apksim] binder reply " + code + " from handle " + handle + " threw: " + e);
                status = EXCEPTION;
                bytes = new byte[0];
              }
              writeFrame(REPLY, tx, status, 0, 0, 0, bytes == null ? new byte[0] : bytes);
            }
          } finally {
            answer.close();
          }
        } else {
          transfer(REPLY, tx, answer.status, 0, 0, 0, answer.data == null ? new byte[0] : answer.data, null, answer.release);
        }
      } catch (IOException e) {
        close();
      }
    }

    /** A call out: its reply, or a dead connection. */
    Answer call(int handle, int code, int flags, byte[] payload, PayloadWriter writer, Runnable release)
        throws IOException, InterruptedException {
      int tx = nextTx.getAndIncrement();
      if ((flags & ONEWAY) != 0) {
        transfer(TX, tx, handle, code, flags, 0, payload, writer, release);
        return new Answer(OK, null);
      }
      Waiter w = enter();
      boolean interrupted = false;
      try {
        waiting.put(tx, w);
        transfer(TX, tx, handle, code, flags, w.chain, payload, writer, release);
        while (true) {
          Object next;
          try {
            next = w.inbox.take();
          } catch (InterruptedException e) {
            if (!nested) throw e;
            interrupted = true;  // the binder driver waits on, and so does the thread's interrupt
            continue;
          }
          if (next instanceof Runnable task) task.run();
          else if (((Answer) next).data == null) throw new EOFException();
          else return (Answer) next;
        }
      } finally {
        waiting.remove(tx);
        leave(w);
        if (interrupted) Thread.currentThread().interrupt();
      }
    }

    void close() {
      synchronized (this) {
        if (closed) return;
        closed = true;
      }
      try {
        socket.close();
      } catch (IOException ignored) {
        // Already closed.
      }
      oneway.shutdown();
      for (Transfer key : transfers.keySet()) release(key);
      accepted.remove(this);
      for (Integer tx : waiting.keySet()) {
        Waiter w = waiting.remove(tx);
        if (w != null) w.inbox.add(GONE);
      }
      if (port >= 0) {
        out.remove(port, this);
        died(port);
      }
    }
  }
}
