package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.webview.Mac;
import java.io.DataInputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.TimeZone;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/** One WebView sandbox binding. AndroidX speaks Chromium's AIDL even when the app shrinks its classes.
 * Each isolate runs in a separate JavaScriptCore process (native/jsengine.c), independent of WebView pages. */
final class JsSandbox {
  static final Component COMPONENT = new Component("com.android.webview", "org.chromium.android_webview.js_sandbox.service.JsSandboxService0");
  private static final String COMMON = "org.chromium.android_webview.js_sandbox.common.";
  private static final String SERVICE = COMMON + "IJsSandboxService", ISOLATE = COMMON + "IJsSandboxIsolate";
  private static final int CREATE = 1, FEATURES = 2, EVALUATE = 1, CLOSE = 2, RESULT = 1, ERROR = 2;
  private static final String STRING = "(Ljava/lang/String;)V";
  private static final int MEMORY_LIMIT_MB = 1024; // native/jsengine.c

  /** Only the installed helper beside the trusted browser, never a guest path or PATH lookup. */
  static Path engine() {
    if (!Mac.installed()) return null;
    try {
      Path jar = Path.of(Mac.class.getProtectionDomain().getCodeSource().getLocation().toURI()).toRealPath();
      Path file = jar.resolveSibling("runtime/apksim-jsengine");
      return Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS) && Files.isExecutable(file) ? file : null;
    } catch (IOException | java.net.URISyntaxException e) {
      return null;
    }
  }

  private final Vm vm;
  private final Path engine;
  private final Runnable disconnected;
  private final Set<Isolate> isolates = new HashSet<>();
  private boolean closed;
  final Obj binder;

  JsSandbox(Vm vm, Path engine, Runnable disconnected) {
    this.vm = vm;
    this.engine = engine;
    this.disconnected = disconnected;
    binder = Binders.host(vm, SERVICE, this::transact);
  }

  private synchronized boolean transact(int code, Obj data, Obj reply, int flags) {
    if (code != CREATE && code != FEATURES) return false;
    vm.call(data, "enforceInterface", STRING, SERVICE);
    if (closed) throw Platform.error(vm, "Landroid/os/DeadObjectException;", "sandbox closed");
    Parcels out = Parcels.of(reply);
    out.writeInt(0); // writeNoException
    if (code == FEATURES) {
      // Only string transactions. File descriptors and unlimited evaluations use a different AIDL callback.
      out.writeStrings(new String[]{"ISOLATE_TERMINATION"});
    } else {
      Isolate isolate = new Isolate();
      vm.threads.track(isolate);
      isolates.add(isolate);
      out.writeBinder(Binders.host(vm, ISOLATE, isolate::transact));
    }
    return true;
  }

  void close() {
    List<Isolate> active;
    synchronized (this) {
      closed = true;
      active = List.copyOf(isolates);
      isolates.clear();
    }
    for (Isolate isolate : active) isolate.shutdownNow();
  }

  /** The serial queue preserves script state and order. Guest teardown also calls shutdownNow, even
   * when the client forgot to unbind or a script never returns. Interrupting a pipe read alone won't do. */
  private final class Isolate extends ThreadPoolExecutor {
    private volatile Process process;

    Isolate() {
      super(1, 1, 0, TimeUnit.SECONDS, new LinkedBlockingQueue<>(),
          task -> vm.threads.serviceWorker("apksim-js-isolate", task));
    }

    boolean transact(int code, Obj data, Obj reply, int flags) {
      if (code != EVALUATE && code != CLOSE) return false;
      vm.call(data, "enforceInterface", STRING, ISOLATE);
      if (code == CLOSE) {
        shutdownNow();
      } else {
        Parcels in = Parcels.of(data);
        String script = in.readString();
        Obj callback = in.readBinder(vm);
        if (script == null || callback == null) throw new Vm.Thrown(new NullPointerException("missing script or callback"));
        try { execute(() -> evaluate(script, callback)); }
        catch (RejectedExecutionException e) { throw Platform.error(vm, "Landroid/os/DeadObjectException;", "isolate closed"); }
      }
      Parcels.of(reply).writeInt(0);
      return true;
    }

    @Override public List<Runnable> shutdownNow() {
      List<Runnable> pending = super.shutdownNow();
      synchronized (JsSandbox.this) { isolates.remove(this); }
      Process p = process;
      if (p != null) stopEngine(p);
      return pending;
    }

    // The helper also watches EOF while executing script. A sandbox may deny the signal.
    private static void stopEngine(Process p) {
      p.destroyForcibly();
      try { p.getOutputStream().close(); }
      catch (IOException ignored) { /* already closed */ }
    }

    private void failed(String reason) {
      synchronized (JsSandbox.this) {
        if (closed || isShutdown() || vm.threads.closed) return;
        closed = true;
      }
      System.err.println("[apksim] JavaScriptSandbox: " + reason);
      JsSandbox.this.close();
      disconnected.run();
    }

    private void evaluate(String script, Obj callback) {
      try {
        if (process == null) {
          ProcessBuilder builder = new ProcessBuilder(engine.toString(), String.valueOf(MEMORY_LIMIT_MB));
          builder.environment().clear();
          builder.environment().put("TZ", TimeZone.getDefault().getID().replaceFirst("^(GMT[+-][0-9]+):00$", "$1"));
          process = builder.redirectError(ProcessBuilder.Redirect.INHERIT).start();
          if (isShutdown()) { stopEngine(process); return; }
          process.onExit().thenAccept(p -> {
            if (!isShutdown()) vm.framework.loopers.postMain(() -> failed("isolate exited with status " + p.exitValue()));
          });
        }
        // The helper reads and writes native-order UTF-16 code units, including unpaired surrogates.
        ByteBuffer input = ByteBuffer.allocate(Math.addExact(4, Math.multiplyExact(script.length(), 2))).order(ByteOrder.nativeOrder());
        input.putInt(script.length()).asCharBuffer().put(script);
        process.getOutputStream().write(input.array());
        process.getOutputStream().flush();
        DataInputStream answer = new DataInputStream(process.getInputStream());
        int status = answer.readUnsignedByte();
        int count = Integer.reverseBytes(answer.readInt()); // little-endian Mac
        // An answer larger than the guest Parcel limit cannot be delivered. Keep it out of the host heap.
        if (count < 0 || count >= (64 << 20) / Character.BYTES) throw new IOException("oversized sandbox result");
        byte[] bytes = new byte[count * Character.BYTES];
        answer.readFully(bytes);
        if (isShutdown()) return;
        String text = ByteBuffer.wrap(bytes).order(ByteOrder.nativeOrder()).asCharBuffer().toString();
        try (Parcels out = new Parcels()) {
          Obj parcel = Parcels.peer(vm, out);
          vm.call(parcel, "writeInterfaceToken", STRING, ISOLATE + "Callback");
          if (status == 'E') out.writeInt(0); // JS_EVALUATION_ERROR
          out.writeString(text);
          try {
            if ((int) vm.call(callback, "transact", "(I" + Parcels.TYPE + Parcels.TYPE + "I)Z",
                status == 'E' ? ERROR : RESULT, parcel, null, 1) == 0) failed("callback refused the result");
          } catch (Vm.Thrown ignored) {
            // An exception from a one-way callback stays with the client.
          }
        }
      } catch (IOException | RuntimeException | OutOfMemoryError e) {
        failed("isolate failed: " + e.getClass().getSimpleName());
      }
    }
  }
}
