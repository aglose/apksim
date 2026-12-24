package dev.apksim.uiserver;

import android.app.UiAutomation;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.graphics.PixelFormat;
import android.net.LocalServerSocket;
import android.net.LocalSocket;
import android.net.LocalSocketAddress;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import android.system.StructPollfd;
import android.util.Log;
import android.view.InputDevice;
import android.view.InputEvent;
import android.view.KeyCharacterMap;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.WindowManager;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityWindowInfo;
import android.widget.TextView;
import androidx.test.runner.MonitoringInstrumentation;
import androidx.test.uiautomator.By;
import androidx.test.uiautomator.UiDevice;
import androidx.test.uiautomator.UiObject2;
import androidx.test.uiautomator.Until;
import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.FileDescriptor;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.io.PrintWriter;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * A screen-reading server run with `am instrument -w dev.apksim.uiserver/.UiServer &`, as the Android CLI runs its
 * layout server: it reports status 200 once listening on the local socket {@value #SOCKET}, answers an ordered
 * broadcast {@value #GET_INFO} with its version and socket, polls the socket before each accept, and only takes
 * connections from the shell user (adb). One request per line:
 * <ul>
 *   <li>{@code texts}: every text and content description in the windows, one per line, then an empty line;</li>
 *   <li>{@code nodes STRATEGY}: how many nodes the windows have, walked with that prefetching strategy (API 33), or
 *       {@code IllegalArgumentException};</li>
 *   <li>{@code root}: the active window's root node, read again after a refresh ({@link #root}), or the exception that ended it;</li>
 *   <li>{@code overlay}: an overlay window as a service adds one, small and not focusable, or it goes again; then {@code ok};</li>
 *   <li>{@code refresh}: whether the node {@code root} read last is still there;</li>
 *   <li>{@code tap X Y}: a tap at screen pixels X,Y through UiAutomation, then {@code ok};</li>
 *   <li>{@code key CODE META [3]}: a key press through UiAutomation, with 3 through its hidden overload of three
 *       arguments (Maestro 2.13), then {@code true} or {@code false}, what the injection answered;</li>
 *   <li>{@code motion ACTION FINGERS [INDEX [ID]]}: one motion event of that masked action through UiAutomation, for the
 *       finger at INDEX (the last one when left out), whose ids count up from ID (0), then {@code true} or
 *       {@code false};</li>
 *   <li>{@code pinch open|close}: UiAutomator's {@code UiObject2.pinchOpen} or {@code pinchClose} on what is described
 *       "touch pad", then {@code ok}, or the exception that ended it;</li>
 *   <li>{@code descriptor}: {@code ok}, and the connection goes on over the socket's file descriptor: one line comes
 *       back upper-cased, read and written with Os.poll, recvfrom and sendto, and the connection closes;</li>
 *   <li>{@code sockets NAME}: {@code ok}, or what went wrong in that check of a connection within this process
 *       ({@link #sockets});</li>
 *   <li>{@code crash-handler}: the process's default uncaught-exception handler;</li>
 *   <li>{@code finish}: {@code ok}, and the instrumentation finishes.</li>
 * </ul>
 * With {@code -e how listen} (or {@code listen-throw}, which then throws in onCreate) it logs the toasts that its UiAutomation's
 * listener hears. With {@code -e how HOW} it is one of the servers that do not end by themselves when it is stopped: {@code slow-start}
 * (status 100, then two seconds in onCreate, at whose end it sets a crash handler of its own), {@code accept} ({@link #acceptOnly}), {@code pool} (the same in a pool of one
 * thread, with a second task queued), {@code poll} ({@link #pollOnly}), {@code handler} ({@link #ownHandler}) or {@code status} (reports more than a client that does
 * not read lets through).
 */
public class UiServer extends MonitoringInstrumentation {
  static final String SOCKET = "dev.apksim.uiserver";
  static final String GET_INFO = "dev.apksim.uiserver.GET_INFO";
  // Linux's, which OsConstants does not have.
  private static final int MSG_DONTWAIT = 0x40;
  private static final int MSG_NOSIGNAL = 0x4000;
  /** More bytes than a loopback connection holds unread, on a Mac and on Linux. */
  private static final int MUCH = 16 << 20;
  private volatile boolean finished;
  private volatile AccessibilityNodeInfo root;
  private TextView overlay;
  private String how;
  private Thread.UncaughtExceptionHandler appHandler;

  @Override
  public void onCreate(Bundle arguments) {
    appHandler = Thread.getDefaultUncaughtExceptionHandler();
    super.onCreate(arguments);
    how = arguments.getString("how", "");
    if (how.equals("listen") || how.equals("listen-throw")) {
      // A listener on its UiAutomation that logs what it hears (toasts): none may reach it once this server has ended,
      // or never started (listen-throw: onCreate fails after it set the listener).
      getUiAutomation().setOnAccessibilityEventListener(e -> Log.i(SOCKET, "heard: " + e.getText()));
      if (how.equals("listen-throw")) throw new IllegalStateException("onCreate failed after it set a listener");
    }
    if (how.equals("slow-start")) {
      sendStatus(100, new Bundle());
      long end = System.nanoTime() + 2_000_000_000L;
      while (System.nanoTime() < end) {
        try {
          Thread.sleep(50);
        } catch (InterruptedException e) {
          Log.w(SOCKET, "the main thread was interrupted");
        }
      }
      Thread.setDefaultUncaughtExceptionHandler((t, e) -> Log.e(SOCKET, "uncaught", e));
      new Handler(Looper.getMainLooper()).post(() -> logHandler("a stop during onCreate"));
    }
    start();
  }

  @Override
  public void onStart() {
    super.onStart();
    try {
      String version;
      try (InputStream in = getContext().getAssets().open("VERSION")) {
        version = new String(in.readAllBytes(), StandardCharsets.UTF_8).trim();
      }
      LocalServerSocket server = new LocalServerSocket(SOCKET);
      getTargetContext().registerReceiver(new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
          setResultCode(1);
          setResultData("version=" + version + " socket=" + SOCKET);
        }
      }, new IntentFilter(GET_INFO), Context.RECEIVER_EXPORTED);
      if (how.equals("handler")) {
        ownHandler();
        sendStatus(200, new Bundle());
        return;
      }
      sendStatus(200, new Bundle());
      if (how.equals("status")) {
        Bundle much = new Bundle();
        much.putString("much", "x".repeat(100_000));
        for (int i = 0; i < 500; i++) sendStatus(300, much);
        return;
      }
      if (how.equals("pool")) {
        ExecutorService pool = Executors.newSingleThreadExecutor();
        for (int i = 0; i < 2; i++) pool.execute(() -> acceptOnly(server));
        return;
      }
      if (how.equals("accept") || how.equals("poll")) {
        new Thread(() -> {
          if (how.equals("accept")) acceptOnly(server);
          else pollOnly(server);
        }, "uiserver-" + how).start();
        return;
      }
      while (!finished) {
        StructPollfd p = new StructPollfd();
        p.fd = server.getFileDescriptor();
        p.events = (short) OsConstants.POLLIN;
        if (Os.poll(new StructPollfd[] {p}, 1000) == 0) continue;
        LocalSocket client = server.accept();
        int uid = client.getPeerCredentials().getUid();
        if (uid != 2000 && uid != 0 && uid != android.os.Process.myUid()) {
          client.close();
          continue;
        }
        Thread t = new Thread(() -> serve(client), "uiserver-client");
        t.setDaemon(true);
        t.start();
      }
      server.close();
    } catch (Exception e) {
      Bundle b = new Bundle();
      b.putString("error", String.valueOf(e));
      finish(1, b);
    }
  }

  /** Ends with an exception nothing catches when its socket is closed. */
  private static void acceptOnly(LocalServerSocket server) {
    try {
      while (true) server.accept().close();
    } catch (IOException e) {
      throw new IllegalStateException(e);
    }
  }

  /** Sets a crash handler of its own and never finishes; once stopped, it logs whose the default is then. */
  private void ownHandler() {
    Thread.setDefaultUncaughtExceptionHandler((t, e) -> Log.e(SOCKET, "uncaught", e));
    new Thread(() -> {
      try {
        Thread.sleep(Long.MAX_VALUE);
      } catch (InterruptedException stopped) {
        SystemClock.sleep(500);
        logHandler("the stop");
      }
    }, "uiserver-handler").start();
  }

  private void logHandler(String after) {
    Thread.UncaughtExceptionHandler now = Thread.getDefaultUncaughtExceptionHandler();
    Log.i(SOCKET, "default handler after " + after + ": " + (now == appHandler ? "the app's" : now));
  }

  /** Goes on polling whatever happens, until poll says something else than that a connection waits. */
  private static void pollOnly(LocalServerSocket server) {
    StructPollfd p = new StructPollfd();
    p.fd = server.getFileDescriptor();
    p.events = (short) OsConstants.POLLIN;
    while (true) {
      try {
        if (Os.poll(new StructPollfd[] {p}, 1000) == 0) continue;
        if (p.revents != OsConstants.POLLIN) {
          Log.i(SOCKET, "poll of a closed server: " + (p.revents == OsConstants.POLLNVAL ? "POLLNVAL" : p.revents));
          return;
        }
        server.accept().close();
      } catch (Exception e) {
        // Tries again.
      }
    }
  }

  private void serve(LocalSocket client) {
    try (client) {
      BufferedReader in = new BufferedReader(new InputStreamReader(client.getInputStream(), StandardCharsets.UTF_8));
      OutputStream raw = client.getOutputStream();
      PrintWriter out = new PrintWriter(new java.io.OutputStreamWriter(raw, StandardCharsets.UTF_8), true);
      String line;
      while ((line = in.readLine()) != null) {
        String[] a = line.trim().split(" +");
        switch (a[0]) {
          case "texts" -> {
            for (String s : texts()) out.println(s);
            out.println();
          }
          case "nodes" -> {
            int strategy = Integer.parseInt(a[1]);
            try {
              int n = 0;
              for (AccessibilityWindowInfo w : getUiAutomation().getWindows()) n += count(w.getRoot(strategy), strategy);
              out.println(n);
            } catch (IllegalArgumentException e) {
              out.println("IllegalArgumentException");
            }
          }
          case "root" -> out.println(root());
          case "overlay" -> {
            runOnMainSync(this::overlay);
            out.println("ok");
          }
          case "refresh" -> out.println(root.refresh());
          case "tap" -> {
            tap(Float.parseFloat(a[1]), Float.parseFloat(a[2]));
            out.println("ok");
          }
          case "key" -> out.println(key(Integer.parseInt(a[1]), Integer.parseInt(a[2]), a.length > 3));
          case "motion" -> out.println(motion(Integer.parseInt(a[1]), Integer.parseInt(a[2]),
              a.length > 3 ? Integer.parseInt(a[3]) : Integer.parseInt(a[2]) - 1, a.length > 4 ? Integer.parseInt(a[4]) : 0));
          case "pinch" -> out.println(pinch(a[1].equals("open")));
          case "descriptor" -> {
            out.println("ok");
            overDescriptor(client.getFileDescriptor());
            return;
          }
          case "sockets" -> out.println(sockets(a[1]));
          case "crash-handler" -> out.println(Thread.getDefaultUncaughtExceptionHandler());
          case "finish" -> {
            out.println("ok");
            finished = true;
            finish(0, new Bundle());
            logHandler("finish");
            return;
          }
          default -> out.println("error: unknown request " + a[0]);
        }
      }
    } catch (Exception e) {
      // The client went away.
    }
  }

  /** As a server that bounds each read and write by a deadline does: never blocking in the call, waiting in poll. */
  private static void overDescriptor(FileDescriptor fd) throws Exception {
    String first;
    byte[] buffer = new byte[256];
    try {
      first = "read " + Os.recvfrom(fd, buffer, 0, buffer.length, MSG_DONTWAIT, null);
    } catch (ErrnoException e) {
      first = OsConstants.errnoName(e.errno);  // the client sends nothing before it has this line
    }
    send(fd, first + " " + poll(fd, OsConstants.POLLIN, 50) + "\n");
    ByteArrayOutputStream line = new ByteArrayOutputStream();
    while (line.size() == 0 || line.toByteArray()[line.size() - 1] != '\n') {
      if (poll(fd, OsConstants.POLLIN, 5000) == 0) throw new IOException("nothing to read");
      int n = Os.recvfrom(fd, buffer, 0, buffer.length, MSG_DONTWAIT, null);
      if (n == 0) throw new IOException("closed");
      line.write(buffer, 0, n);
    }
    send(fd, line.toString("UTF-8").toUpperCase(Locale.ROOT));
  }

  /** What a server may do with a LocalSocket whose descriptor it has asked for, on a connection of its own. */
  private static String sockets(String name) {
    LocalServerSocket listening = null;
    try (LocalSocket client = new LocalSocket()) {
      listening = new LocalServerSocket(SOCKET + ".pair");
      client.connect(new LocalSocketAddress(SOCKET + ".pair"));
      client.setSoTimeout(5000);
      try (LocalSocket server = listening.accept()) {
        return switch (name) {
          case "stream-close" -> streamClose(client, server);
          case "send-all" -> sendAll(client, server);
          case "send-part" -> sendPart(client, server);
          case "send-dontwait" -> sendDontWait(client);
          case "close-while-sending" -> closeWhileSending(client);
          case "read-timeout" -> readTimeout(server);
          case "close-while-reading" -> closeWhileReading(client, server);
          case "interrupt" -> interrupt(client, server);
          case "close-while-accepting" -> closeWhileWaiting(listening, false);
          case "close-while-polling" -> closeWhileWaiting(listening, true);
          default -> "unknown";
        };
      }
    } catch (Exception e) {
      return e.toString().replace('\n', ' ');
    } finally {
      Thread.interrupted();
      try {
        if (listening != null) listening.close();
      } catch (IOException e) {
        // Closed all the same.
      }
    }
  }

  /** Closing the output stream alone ends the connection, whoever has its descriptor. */
  private static String streamClose(LocalSocket client, LocalSocket server) throws Exception {
    server.getFileDescriptor();
    OutputStream out = server.getOutputStream();
    out.write("bye".getBytes(StandardCharsets.UTF_8));
    out.close();
    String got = new String(client.getInputStream().readAllBytes(), StandardCharsets.UTF_8);  // up to the end, or a timeout
    if (!got.equals("bye")) return "read " + got;
    return server.getFileDescriptor() == null ? "ok" : "the closed socket has a descriptor";
  }

  /** Without MSG_DONTWAIT, sendto waits until all is taken. */
  private static String sendAll(LocalSocket client, LocalSocket server) throws Exception {
    byte[] data = new byte[MUCH];
    for (int i = 0; i < data.length; i++) data[i] = (byte) (i * 31 >> 8);
    byte[][] got = new byte[1][];
    Thread reader = new Thread(() -> {
      try {
        got[0] = server.getInputStream().readAllBytes();
      } catch (IOException e) {
        // Told by what is missing.
      }
    });
    reader.start();
    int n = Os.sendto(client.getFileDescriptor(), data, 0, data.length, 0, null, 0);
    client.close();
    reader.join(10_000);
    if (n != data.length) return "sent " + n + " of " + data.length;
    return java.util.Arrays.equals(got[0], data) ? "ok" : "other bytes came";
  }

  /** An error after some bytes went: how many did, which is what the peer read or more. */
  private static String sendPart(LocalSocket client, LocalSocket server) throws Exception {
    int part = 8 << 20;
    byte[] data = new byte[2 * MUCH];
    FileDescriptor from = server.getFileDescriptor();
    Thread reader = new Thread(() -> {
      try {
        // As fast as the sender, which a send(2) of everything then keeps busy until the connection ends.
        byte[] b = new byte[128 << 10];
        for (int left = part; left > 0; ) left -= Os.recvfrom(from, b, 0, Math.min(left, b.length), 0, null);
        server.close();
      } catch (ErrnoException | IOException e) {
        // Told by the count.
      }
    });
    reader.start();
    int n = Os.sendto(client.getFileDescriptor(), data, 0, data.length, MSG_NOSIGNAL, null, 0);
    reader.join(10_000);
    return n >= part && n < data.length ? "ok" : "sent " + n;
  }

  /** With MSG_DONTWAIT, sendto takes what there is room for, though nobody reads. */
  private static String sendDontWait(LocalSocket client) throws Exception {
    FileDescriptor fd = client.getFileDescriptor();
    int n = send(fd, MSG_DONTWAIT);
    return n > 0 && n < MUCH ? "ok" : n == -1 ? "sendto waits" : "sent " + n;
  }

  /** close() in another thread ends a sendto that waits for a reader: it says how much went. */
  private static String closeWhileSending(LocalSocket client) throws Exception {
    client.setSoTimeout(0);
    FileDescriptor fd = client.getFileDescriptor();
    Thread closer = new Thread(() -> {
      SystemClock.sleep(300);
      try {
        client.close();
      } catch (IOException e) {
        // Told by the sender.
      }
    });
    closer.start();
    int n = send(fd, 0);
    return n > 0 && n < MUCH ? "ok" : n == -1 ? "sendto goes on" : "sent " + n;
  }

  /** What sendto says to so much; -1 while it has not returned after 3 s. */
  private static int send(FileDescriptor fd, int flags) throws Exception {
    int[] sent = {-1};
    Thread sender = new Thread(() -> {
      try {
        sent[0] = Os.sendto(fd, new byte[MUCH], 0, MUCH, flags, null, 0);
      } catch (Exception e) {
        sent[0] = 0;
      }
    });
    sender.setDaemon(true);
    sender.start();
    sender.join(3000);
    return sent[0];
  }

  /** A blocking recvfrom gives up after setSoTimeout. */
  private static String readTimeout(LocalSocket server) throws Exception {
    FileDescriptor fd = server.getFileDescriptor();
    server.setSoTimeout(200);
    String ended = receive(fd);
    return ended.equals("EAGAIN") ? "ok" : ended;
  }

  /** close() in another thread ends a blocking recvfrom, and the peer's read. */
  private static String closeWhileReading(LocalSocket client, LocalSocket server) throws Exception {
    FileDescriptor fd = server.getFileDescriptor();
    Thread closer = new Thread(() -> {
      SystemClock.sleep(300);
      try {
        server.close();
      } catch (IOException e) {
        // Told by the reader.
      }
    });
    closer.start();
    String ended = receive(fd);
    closer.join();
    int end = client.getInputStream().read();
    return !ended.startsWith("E") ? ended : end == -1 ? "ok" : "the peer read " + end;
  }

  /** close() in another thread ends an accept that waits with an IOException, and a poll with POLLNVAL. */
  private static String closeWhileWaiting(LocalServerSocket listening, boolean polling) throws ErrnoException {
    new Thread(() -> {
      SystemClock.sleep(300);
      try {
        listening.close();
      } catch (IOException e) {
        // Told by the one that waits.
      }
    }).start();
    if (polling) {
      int said = poll(listening.getFileDescriptor(), OsConstants.POLLIN, 5000);
      return said == OsConstants.POLLNVAL ? "ok" : "poll said " + said;
    }
    try {
      listening.accept();
      return "accepted";
    } catch (IOException e) {
      return "ok";
    }
  }

  /** The error a blocking recvfrom ends with when nothing comes, or that it goes on after 3 s. */
  private static String receive(FileDescriptor fd) throws Exception {
    String[] ended = {"recvfrom goes on"};
    Thread reader = new Thread(() -> {
      try {
        ended[0] = "read " + Os.recvfrom(fd, new byte[16], 0, 16, 0, null);
      } catch (ErrnoException e) {
        ended[0] = OsConstants.errnoName(e.errno);
      } catch (Exception e) {
        ended[0] = e.toString();
      }
    });
    reader.setDaemon(true);
    reader.start();
    reader.join(3000);
    return ended[0];
  }

  /** An interrupted thread's reads and writes go on, and the connection stays. */
  private static String interrupt(LocalSocket client, LocalSocket server) throws Exception {
    server.getOutputStream().write('s');
    Thread.currentThread().interrupt();
    client.getOutputStream().write('c');
    int got = client.getInputStream().read();
    if (!Thread.interrupted()) return "no longer interrupted";
    if (got != 's') return "read " + got;
    int back = server.getInputStream().read();
    return back == 'c' ? "ok" : "the peer read " + back;
  }

  private static int poll(FileDescriptor fd, int events, int timeoutMs) throws ErrnoException {
    StructPollfd p = new StructPollfd();
    p.fd = fd;
    p.events = (short) events;
    return Os.poll(new StructPollfd[] {p}, timeoutMs) == 0 ? 0 : p.revents;
  }

  private static void send(FileDescriptor fd, String text) throws Exception {
    byte[] b = text.getBytes(StandardCharsets.UTF_8);
    for (int at = 0; at < b.length; ) {
      if ((poll(fd, OsConstants.POLLOUT, 5000) & OsConstants.POLLOUT) == 0) throw new IOException("cannot write");
      at += Os.sendto(fd, b, at, b.length - at, MSG_DONTWAIT | MSG_NOSIGNAL, null, 0);
    }
  }

  private List<String> texts() {
    UiAutomation ua = getUiAutomation();
    try {
      ua.waitForIdle(100, 2000);
    } catch (java.util.concurrent.TimeoutException e) {
      // Still changing (an animation): read it as it is.
    }
    List<String> out = new ArrayList<>();
    for (AccessibilityWindowInfo w : ua.getWindows()) collect(w.getRoot(), out);
    return out;
  }

  /** What a tool asks a node that UiAutomation gave it, in one line. */
  private String root() {
    try {
      AccessibilityNodeInfo n = root = getUiAutomation().getRootInActiveWindow();
      if (n == null) return "null";
      boolean there = n.refresh();
      List<String> texts = new ArrayList<>();
      collect(n, texts);
      return n.getPackageName() + " refresh=" + there + " children=" + n.getChildCount() + " child=" + (n.getChildCount() > 0 && n.getChild(0) != null)
          + " parent=" + (n.getParent() != null) + " window=" + (n.getWindow() != null) + " windows=" + getUiAutomation().getWindows().size()
          + " back=" + (n.getChildCount() > 0 && n.equals(n.getChild(0).getParent())) + " texts=" + texts;
    } catch (RuntimeException e) {
      return e.toString().replace('\n', ' ');
    }
  }

  private void overlay() {
    WindowManager windows = getTargetContext().getSystemService(WindowManager.class);
    if (overlay != null) {
      windows.removeViewImmediate(overlay);
      overlay = null;
      return;
    }
    overlay = new TextView(getTargetContext());
    overlay.setText("overlay");
    windows.addView(overlay, new WindowManager.LayoutParams(200, 100, WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE, PixelFormat.TRANSLUCENT));
  }

  private static void collect(AccessibilityNodeInfo n, List<String> out) {
    if (n == null) return;
    if (n.getText() != null) out.add(n.getText().toString());
    if (n.getContentDescription() != null) out.add(n.getContentDescription().toString());
    for (int i = 0; i < n.getChildCount(); i++) collect(n.getChild(i), out);
  }

  private static int count(AccessibilityNodeInfo n, int strategy) {
    if (n == null) return 0;
    int c = 1;
    for (int i = 0; i < n.getChildCount(); i++) c += count(n.getChild(i, strategy), strategy);
    return c;
  }

  private void tap(float x, float y) {
    UiAutomation ua = getUiAutomation();
    long down = SystemClock.uptimeMillis();
    MotionEvent e = MotionEvent.obtain(down, down, MotionEvent.ACTION_DOWN, x, y, 0);
    e.setSource(InputDevice.SOURCE_TOUCHSCREEN);
    ua.injectInputEvent(e, true);
    e = MotionEvent.obtain(down, down + 50, MotionEvent.ACTION_UP, x, y, 0);
    e.setSource(InputDevice.SOURCE_TOUCHSCREEN);
    ua.injectInputEvent(e, true);
  }

  private String pinch(boolean open) {
    try {
      UiObject2 pad = UiDevice.getInstance(this).wait(Until.findObject(By.desc("touch pad")), 5000);
      if (open) pad.pinchOpen(0.5f);
      else pad.pinchClose(0.5f);
      return "ok";
    } catch (RuntimeException e) {
      return e.toString().replace('\n', ' ');
    }
  }

  /** One event of ACTION with FINGERS pointers, 50 px apart, their ids from FIRST up. */
  private boolean motion(int action, int fingers, int index, int first) {
    MotionEvent.PointerProperties[] ids = new MotionEvent.PointerProperties[fingers];
    MotionEvent.PointerCoords[] at = new MotionEvent.PointerCoords[fingers];
    for (int i = 0; i < fingers; i++) {
      ids[i] = new MotionEvent.PointerProperties();
      ids[i].id = first + i;
      at[i] = new MotionEvent.PointerCoords();
      at[i].x = 200 + 50 * (first + i);
      at[i].y = 400;
    }
    long now = SystemClock.uptimeMillis();
    int indexed = action | index << MotionEvent.ACTION_POINTER_INDEX_SHIFT;
    MotionEvent e = MotionEvent.obtain(now, now, indexed, fingers, ids, at, 0, 0, 1, 1, 0, 0,
        fingers > 1 ? InputDevice.SOURCE_TOUCHSCREEN : InputDevice.SOURCE_MOUSE, 0);
    return getUiAutomation().injectInputEvent(e, true);
  }

  /** A press and release as UiDevice.pressKeyCode and Maestro's InputInjector make them. */
  private boolean key(int code, int meta, boolean threeArguments) throws ReflectiveOperationException {
    UiAutomation ua = getUiAutomation();
    long now = SystemClock.uptimeMillis();
    boolean ok = true;
    for (int action : new int[] {KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP}) {
      KeyEvent e = new KeyEvent(now, now, action, code, 0, meta, KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0, InputDevice.SOURCE_KEYBOARD);
      ok &= threeArguments
          ? (Boolean) UiAutomation.class.getMethod("injectInputEvent", InputEvent.class, boolean.class, boolean.class)
              .invoke(ua, e, true, false)
          : ua.injectInputEvent(e, true);
    }
    return ok;
  }
}
