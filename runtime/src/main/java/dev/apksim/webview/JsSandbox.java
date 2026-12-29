package dev.apksim.webview;

import android.content.ComponentName;
import android.content.ServiceConnection;
import android.content.res.AssetFileDescriptor;
import android.os.Binder;
import android.os.DeadObjectException;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Parcel;
import android.os.ParcelFileDescriptor;
import android.os.RemoteException;
import dev.apksim.HostOs;
import dev.apksim.LocalSockets;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.EOFException;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TimeZone;
import java.util.WeakHashMap;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.Executor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicLong;

/**
 * The WebView package's JavaScript sandbox service, which {@code androidx.javascriptengine} binds, on a Mac: each
 * isolate is a process of its own, {@code apksim-jsengine} (native/jsengine.c), that runs its scripts with the system's
 * JavaScriptCore. docs/internals/webview.md "androidx.javascriptengine" says why.
 *
 * <p>Nothing of it exists until an app binds the service: TestActivities asks here only for that component, once
 * nothing else took the bind.
 */
public final class JsSandbox {
  // The library's AIDL interfaces (its 1.0.0 and 1.1.1 have the same), by number: apksim has no copy of them, and an app
  // that R8 shrank has them under other names.
  private static final String PACKAGE = "org.chromium.android_webview.js_sandbox.common.";
  private static final String SERVICE = PACKAGE + "IJsSandboxService";
  private static final String ISOLATE = PACKAGE + "IJsSandboxIsolate";
  private static final String CALLBACK = PACKAGE + "IJsSandboxIsolateCallback";
  private static final String FD_CALLBACK = PACKAGE + "IJsSandboxIsolateSyncCallback";
  private static final int CREATE_ISOLATE = 1;
  private static final int GET_SUPPORTED_FEATURES = 2;
  private static final int EVALUATE = 1;
  private static final int CLOSE = 2;
  private static final int EVALUATE_WITH_FD = 4;
  private static final int REPORT_RESULT = 1;
  private static final int REPORT_ERROR = 2;
  private static final int REPORT_RESULT_WITH_FD = 3;
  private static final int REPORT_ERROR_WITH_FD = 4;
  private static final int JS_EVALUATION_ERROR = 0;
  private static final int MEMORY_LIMIT_EXCEEDED = 1;
  private static final int FILE_DESCRIPTOR_IO_ERROR = 2;

  /**
   * What the service does. Not WASM_FROM_ARRAY_BUFFER, which promises awaited results and named data too, nor
   * ISOLATE_MAX_HEAP_SIZE_LIMIT, ISOLATE_CLIENT, CONSOLE_MESSAGING or MESSAGE_PORTS: the library then leaves them out.
   */
  private static final List<String> FEATURES =
      List.of("ISOLATE_TERMINATION", "EVALUATE_WITHOUT_TRANSACTION_LIMIT", "EVALUATE_FROM_FD");

  /** An isolate's memory, in MB: past it, its process ends with {@link #EXIT_MEMORY}. */
  private static final int MEMORY_LIMIT_MB = 1024;
  private static final int EXIT_MEMORY = 9;

  /** A bind: the service it was given, and the executor its connection is called on (null: the main thread). */
  private record Binding(String owner, ComponentName component, Executor executor, Service service) {}

  private static final Map<ServiceConnection, Binding> BINDINGS = new ConcurrentHashMap<>();
  // AndroidX unbinds on death without closing. Instrumentation still knows the unbound connection.
  // Keep its owner until desktop teardown, without extending the lifetime of ordinary clients.
  private static final Map<ServiceConnection, String> CLIENTS = java.util.Collections.synchronizedMap(new WeakHashMap<>());
  private static final AtomicLong COUNT = new AtomicLong();
  private static volatile boolean toldWhy;

  private JsSandbox() {}

  /** False, as for a service that is not installed, where there is no engine: on Linux. */
  public static boolean bind(String owner, ComponentName component, Executor executor, ServiceConnection connection) {
    Path engine = HostOs.MAC ? Path.of(System.getProperty("apksim.runtime", ""), "apksim-jsengine") : null;
    if (engine == null || !Files.isExecutable(engine)) {
      if (!toldWhy) {
        toldWhy = true;
        System.err.println("[apksim] JavaScriptSandbox: "
            + (engine == null ? "apksim runs its scripts only on a Mac" : engine + " is missing") + "; bindService answers false");
      }
      return false;
    }
    Binding b = new Binding(owner, component, executor, new Service(engine));
    // Bound already by this connection: as on a device, it is not called again.
    if (BINDINGS.putIfAbsent(connection, b) != null) return true;
    if (owner != null && isClient(connection)) CLIENTS.put(connection, owner);
    post(b, () -> {
      if (BINDINGS.get(connection) == b) connection.onServiceConnected(component, b.service);
    });
    return true;
  }

  /** Ends the isolates of CONNECTION's service, whatever they run. False if it holds no bind of this service. */
  public static boolean unbind(ServiceConnection connection) {
    Binding b = BINDINGS.remove(connection);
    if (b == null) return false;
    b.service.end();
    return true;
  }

  /** A desktop app went away. Release its clients even if service death already unbound them. */
  public static List<ServiceConnection> teardown(String pkg) {
    List<ServiceConnection> gone = new ArrayList<>();
    BINDINGS.forEach((connection, b) -> {
      if (!pkg.equals(b.owner)) return;
      b.service.end();
      // Keep the binding through close(): AndroidX unbinds synchronously.
      CLIENTS.remove(connection);
      if (isClient(connection)) releaseClient(connection, b.component);
      BINDINGS.remove(connection, b);
      gone.add(connection);
    });
    List<ServiceConnection> unbound = new ArrayList<>();
    synchronized (CLIENTS) {
      CLIENTS.entrySet().removeIf(entry -> {
        if (!pkg.equals(entry.getValue())) return false;
        unbound.add(entry.getKey());
        return true;
      });
    }
    // close() can itself call unbindService. Never hold the clients lock across the call.
    for (ServiceConnection connection : unbound) releaseClient(connection, null);
    gone.addAll(unbound);
    return gone;
  }

  private static boolean isClient(ServiceConnection connection) {
    return connection.getClass().getName().equals("androidx.javascriptengine.JavaScriptSandbox$ConnectionSetup");
  }

  /**
   * The desktop keeps the guest loader. AndroidX's one-sandbox guard therefore lives on until close(), even
   * after onServiceDisconnected. Close only its own client, via the connection that owns it. If still connecting,
   * AndroidX releases the guard and fails the pending future on disconnect.
   */
  private static void releaseClient(ServiceConnection connection, ComponentName component) {
    try {
      var field = connection.getClass().getDeclaredField("mJsSandbox");
      field.setAccessible(true);
      AutoCloseable client = (AutoCloseable) field.get(connection);
      if (client != null) client.close();
      else if (component != null) connection.onServiceDisconnected(component);
    } catch (Exception | LinkageError e) {
      System.err.println("[apksim] JavaScriptSandbox: could not release desktop client: " + e);
    }
  }

  /** Between tests: nothing of one runs on into the next. */
  public static void reset() {
    CLIENTS.clear();
    List<Isolate> ended = new ArrayList<>();
    for (ServiceConnection c : BINDINGS.keySet()) {
      Binding b = BINDINGS.remove(c);
      if (b != null) ended.addAll(b.service.end());
    }
    long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(2);
    for (Isolate i : ended) {
      try {
        i.worker.join(Math.max(1, TimeUnit.NANOSECONDS.toMillis(deadline - System.nanoTime())));
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        return;
      }
    }
  }

  private static void post(Binding b, Runnable r) {
    if (b.executor != null) b.executor.execute(r);
    else new Handler(Looper.getMainLooper()).post(r);
  }

  /** IJsSandboxService. With no local interface attached, the library talks to it in Parcels, as to another process. */
  private static final class Service extends Binder {
    private final Path engine;
    private final Set<Isolate> isolates = ConcurrentHashMap.newKeySet();
    private volatile boolean ended;

    Service(Path engine) {
      this.engine = engine;
    }

    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code != CREATE_ISOLATE && code != GET_SUPPORTED_FEATURES) return super.onTransact(code, data, reply, flags);
      data.enforceInterface(SERVICE);
      if (ended) throw new DeadObjectException();
      if (code == GET_SUPPORTED_FEATURES) {
        reply.writeNoException();
        reply.writeStringList(FEATURES);
        return true;
      }
      Isolate isolate = new Isolate(this);
      isolates.add(isolate);
      isolate.worker.start();
      if (ended) {  // unbound meanwhile, maybe before it was in the set
        isolate.close();
        throw new DeadObjectException();
      }
      reply.writeNoException();
      reply.writeStrongBinder(isolate);
      return true;
    }

    /** The isolates that ended with it. */
    List<Isolate> end() {
      ended = true;
      List<Isolate> all = new ArrayList<>(isolates);
      for (Isolate i : all) i.close();
      return all;
    }

    /**
     * An isolate's process ended by itself. On a device all isolates share the service's process, so the client hears that
     * the service is gone, and the library fails every evaluation that still waits (SandboxDeadException).
     */
    void died(String why) {
      synchronized (this) {
        if (ended) return;
        ended = true;
      }
      System.err.println("[apksim] JavaScriptSandbox: " + why + "; the sandbox is dead");
      end();
      BINDINGS.forEach((connection, b) -> {
        if (b.service != this) return;
        post(b, () -> {
          if (BINDINGS.get(connection) == b) connection.onServiceDisconnected(b.component);
        });
      });
    }
  }

  /** A script, as text or in a file, and who is told what came of it. */
  private record Evaluation(String code, AssetFileDescriptor file, IBinder callback) {}

  /** IJsSandboxIsolate: its scripts run one after the other, on its worker's behalf in its process. */
  private static final class Isolate extends Binder {
    private final Service service;
    final Thread worker;
    /** Guards the fields below. */
    private final Object lock = new Object();
    private final ArrayDeque<Evaluation> waiting = new ArrayDeque<>();
    private Process process;
    private boolean closed;
    private boolean readingFile;

    Isolate(Service service) {
      this.service = service;
      worker = daemon("apksim-js-isolate-" + COUNT.incrementAndGet(), this::work);
    }

    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      switch (code) {
        case EVALUATE -> {
          data.enforceInterface(ISOLATE);
          String script = data.readString();
          if (script == null) throw new NullPointerException("no script");
          add(new Evaluation(script, null, data.readStrongBinder()));
        }
        case EVALUATE_WITH_FD -> {
          data.enforceInterface(ISOLATE);
          AssetFileDescriptor file = data.readTypedObject(AssetFileDescriptor.CREATOR);  // a duplicate, closed here
          if (file == null) throw new NullPointerException("no file");
          add(new Evaluation(null, file, data.readStrongBinder()));
        }
        case CLOSE -> {
          data.enforceInterface(ISOLATE);
          close();
        }
        default -> {
          return super.onTransact(code, data, reply, flags);
        }
      }
      reply.writeNoException();
      return true;
    }

    private void add(Evaluation e) throws DeadObjectException {
      synchronized (lock) {
        if (!closed) {
          waiting.add(e);
          lock.notifyAll();
          return;
        }
      }
      closeQuietly(e.file);
      if (service.ended) throw new DeadObjectException();
      throw new IllegalStateException("the isolate is closed");
    }

    /**
     * Ends the isolate, also in the middle of a script. Nobody is called back: as with a device's service, a client that
     * closes or unbinds fails its own waiting evaluations (the library's IsolateTerminatedException and
     * SandboxDeadException).
     */
    void close() {
      for (Evaluation e : shut()) closeQuietly(e.file);
    }

    /** Ends it, and gives back the evaluations that had not begun. */
    private List<Evaluation> shut() {
      List<Evaluation> rest;
      Process p;
      synchronized (lock) {
        if (closed) return List.of();
        closed = true;
        rest = new ArrayList<>(waiting);
        waiting.clear();
        p = process;
        if (readingFile) worker.interrupt();  // the app may keep the writing end of a pipe open forever
        lock.notifyAll();
      }
      service.isolates.remove(this);
      if (p != null) stop(p);
      return rest;
    }

    private Evaluation next() throws InterruptedException {
      synchronized (lock) {
        while (!closed && waiting.isEmpty() && process.isAlive()) lock.wait();
        return waiting.poll();  // null once closed
      }
    }

    private void work() {
      Process p = null;
      try {
        ProcessBuilder b = new ProcessBuilder(service.engine.toString(), String.valueOf(MEMORY_LIMIT_MB))
            .redirectError(ProcessBuilder.Redirect.INHERIT);
        b.environment().clear();
        // JavaScriptCore accepts GMT+05 but falls back to the Mac's zone for GMT+05:00.
        String zone = TimeZone.getDefault().getID();
        if (zone.startsWith("GMT") && zone.endsWith(":00")) zone = zone.substring(0, zone.length() - 3);
        b.environment().put("TZ", zone);
        p = b.start();
        synchronized (lock) {
          if (closed) return;
          process = p;
        }
        // Death while idle must also end scripts in the other isolates. While reading a reply the worker
        // sees EOF itself, and can distinguish a memory failure from any other exit.
        p.onExit().thenRun(() -> {
          synchronized (lock) {
            if (readingFile) worker.interrupt();
            lock.notifyAll();
          }
        });
        DataInputStream answers = new DataInputStream(p.getInputStream());
        for (Evaluation e; (e = next()) != null; ) {
          if (!run(e, p, answers)) return;
        }
        if (!isClosed()) service.died("an idle isolate ended with status " + p.exitValue());
      } catch (IOException | InterruptedException | RuntimeException | OutOfMemoryError e) {
        if (!isClosed()) service.died("an isolate's process failed: " + e);
      } finally {
        close();
        if (p != null) stop(p);
      }
    }

    private boolean isClosed() {
      synchronized (lock) {
        return closed;
      }
    }

    /** An answer we could not prepare leaves the library waiting forever unless it hears of service death. */
    private void report(Evaluation e, int error, String text) {
      if (service.ended) return;
      try {
        deliver(e, error, text);
      } catch (IOException | RuntimeException | OutOfMemoryError x) {
        service.died("could not send an evaluation result: " + x);
      }
    }

    /** False if the isolate is over. */
    private boolean run(Evaluation e, Process p, DataInputStream answers) throws IOException, InterruptedException {
      String code = e.code;
      if (e.file != null) {
        try {
          synchronized (lock) {
            if (closed) return false;
            if (!p.isAlive()) throw new InterruptedException();
            readingFile = true;
          }
          code = read(e.file);
        } catch (IOException | IllegalArgumentException | UnsupportedOperationException x) {
          if (!p.isAlive()) throw new InterruptedException();
          if (!isClosed()) report(e, FILE_DESCRIPTOR_IO_ERROR, String.valueOf(x.getMessage()));
          return true;
        } finally {
          synchronized (lock) {
            readingFile = false;
          }
          closeQuietly(e.file);
        }
      }
      int status;
      String text;
      try {
        send(code, p.getOutputStream());
        status = answers.readUnsignedByte();
        text = receive(answers);
      } catch (IOException x) {
        if (isClosed()) return false;
        // It cannot be running on: it closes its ends of the pipes only by ending.
        int exit = p.waitFor();
        if (exit != EXIT_MEMORY) {
          service.died("an isolate's process ended with status " + exit);
          return false;
        }
        String message = "the isolate used more than " + MEMORY_LIMIT_MB + " MB of memory";
        System.err.println("[apksim] JavaScriptSandbox: " + message);
        List<Evaluation> rest = shut();
        report(e, MEMORY_LIMIT_EXCEEDED, message);  // the library then ends the sandbox
        for (Evaluation r : rest) {
          closeQuietly(r.file);
          report(r, MEMORY_LIMIT_EXCEEDED, message);
        }
        return false;
      }
      if (isClosed()) return false;
      report(e, status == 'O' ? -1 : JS_EVALUATION_ERROR, text);
      return true;
    }
  }

  /** The pipe's end stops it wherever its script is; the signal, which a beamed app's sandbox denies, only sooner. */
  private static void stop(Process p) {
    p.destroyForcibly();
    try {
      p.getOutputStream().close();
    } catch (IOException e) {
      // It has ended.
    }
  }

  private static void send(String code, OutputStream to) throws IOException {
    ByteBuffer b = ByteBuffer.allocate(Math.addExact(4, Math.multiplyExact(2, code.length()))).order(ByteOrder.nativeOrder());
    b.putInt(code.length());
    b.asCharBuffer().put(code);
    to.write(b.array());
    to.flush();
  }

  private static String receive(DataInputStream from) throws IOException {
    int units = Integer.reverseBytes(from.readInt());  // both Mac architectures are little-endian
    byte[] text = new byte[Math.multiplyExact(2, units)];
    from.readFully(text);
    return ByteBuffer.wrap(text).order(ByteOrder.nativeOrder()).asCharBuffer().toString();
  }

  /** A script in a file or a pipe, by the rules the library states for it. */
  private static String read(AssetFileDescriptor file) throws IOException, InterruptedException {
    long start = file.getStartOffset(), length = file.getLength();
    if (start < 0) throw new IllegalArgumentException("AssetFileDescriptor offset should be >= 0");
    if (length == AssetFileDescriptor.UNKNOWN_LENGTH && start != 0) {
      throw new UnsupportedOperationException("AssetFileDescriptor offset should be 0 for unknown length");
    }
    if (length != AssetFileDescriptor.UNKNOWN_LENGTH && (length < 0 || length > Integer.MAX_VALUE - 8)) {
      throw new IllegalArgumentException("AssetFileDescriptor should have valid length");
    }
    // A channel, so an interrupt at close even releases a read waiting on an empty pipe.
    try (FileInputStream stream = new FileInputStream(file.getFileDescriptor())) {
      // A duplicate shares the caller's file position, also with other isolates. Only pipes need sequential reads.
      FileChannel channel = stream.getChannel();
      boolean seekable = file.getParcelFileDescriptor().getStatSize() >= 0;
      if (!seekable && start != 0) throw new IOException("cannot seek in a pipe");
      if (!seekable) LocalSockets.awaitScript(file.getFileDescriptor(), channel, length);
      int limit = length == AssetFileDescriptor.UNKNOWN_LENGTH ? Integer.MAX_VALUE : (int) length;
      ByteArrayOutputStream script = new ByteArrayOutputStream();
      ByteBuffer chunk = ByteBuffer.allocate(Math.min(limit, 8192));
      while (script.size() < limit) {
        chunk.clear().limit(Math.min(chunk.capacity(), limit - script.size()));
        int n = seekable ? channel.read(chunk, start + script.size()) : channel.read(chunk);
        if (n <= 0) break;
        script.write(chunk.array(), 0, n);
      }
      if (script.size() < length) throw new EOFException("the script has " + script.size() + " bytes, not " + length);
      return script.toString(StandardCharsets.UTF_8);
    }
  }

  /** Tells E's client: the result if ERROR is -1, otherwise what failed. */
  private static void deliver(Evaluation e, int error, String text) throws IOException {
    boolean fd = e.file != null;
    Parcel data = Parcel.obtain();
    Parcel reply = null;
    ParcelFileDescriptor[] pipe = null;
    boolean writerStarted = false;
    try {
      data.writeInterfaceToken(fd ? FD_CALLBACK : CALLBACK);
      if (error >= 0) data.writeInt(error);
      if (!fd) {
        data.writeString(text);
        callback(e.callback, error < 0 ? REPORT_RESULT : REPORT_ERROR, data, null);
        return;
      }
      // The library drops the last character of an error it reads from a file: a line end, for it to drop.
      byte[] bytes = (error < 0 ? text : text + "\n").getBytes(StandardCharsets.UTF_8);
      reply = Parcel.obtain();
      pipe = LocalSockets.localPipe();
      OutputStream to = new ParcelFileDescriptor.AutoCloseOutputStream(pipe[1]);
      // On a thread of its own: the client may read in the call below, or never.
      daemon("apksim-js-result", () -> {
        try (to) {
          to.write(bytes);
        } catch (IOException x) {
          // The client did not want all of it (a result over its limit).
        }
      }).start();
      writerStarted = true;
      data.writeTypedObject(new AssetFileDescriptor(pipe[0], 0, bytes.length), 0);
      callback(e.callback, error < 0 ? REPORT_RESULT_WITH_FD : REPORT_ERROR_WITH_FD, data, reply);
    } finally {
      if (pipe != null) {
        closeQuietly(pipe[0]);
        if (!writerStarted) closeQuietly(pipe[1]);
      }
      data.recycle();
      if (reply != null) reply.recycle();
    }
  }

  private static void callback(IBinder client, int code, Parcel data, Parcel reply) throws IOException {
    try {
      if (!client.transact(code, data, reply, reply == null ? IBinder.FLAG_ONEWAY : 0)) {
        throw new IOException("the callback did not accept transaction " + code);
      }
      if (reply != null) reply.readException();
    } catch (RemoteException | RuntimeException x) {
      // As from another process: what a callback throws does not reach the service, nor stop the next evaluation.
      System.err.println("[apksim] JavaScriptSandbox: the app's callback failed: " + x);
    }
  }

  private static Thread daemon(String name, Runnable r) {
    Thread t = new Thread(r, name);
    t.setDaemon(true);
    return t;
  }

  private static void closeQuietly(AutoCloseable c) {
    try {
      if (c != null) c.close();
    } catch (Exception e) {
      // Nothing left to do with it.
    }
  }
}
