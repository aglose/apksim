package dev.apksim.serve;

import dev.apksim.skin.Skin;

import java.io.BufferedReader;
import java.io.DataInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.PrintWriter;
import java.io.Writer;
import java.net.InetAddress;
import java.net.Socket;
import java.nio.channels.FileChannel;
import java.nio.channels.FileLock;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.HexFormat;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.stream.Stream;

/**
 * One browser tab and the apksim instance it drives. The instance is an ordinary launch (`apksim --headless --fresh
 * --control auto ... APK`, taken by a warm standby on the Mac when one is ready); this reads its control port from its
 * stderr, opens two control connections to it on loopback (commands, pipelined, and a frame stream), and relays: frames
 * to the tab, a window in flight (two to `--in-flight`, sized from the ping round trip and the frame interval, see
 * {@link #window}; the tab acknowledges each one it draws, and newer frames replace the one waiting; with H.264,
 * a tab that falls behind drops to the next keyframe instead), and the tab's input to the instance, only as the
 * commands {@link #check} allows.
 */
final class Session {
  static final Pattern CONTROL_PORT = Pattern.compile("\\[apksim\\] control port (\\d+)");
  private static final Pattern ADB_PORT = Pattern.compile("^\\[apksim\\] adb device on localhost:(\\d{1,5}) ");
  private static final Pattern DATA_SLOT = Pattern.compile("\\[apksim\\] data slot (.+) pid (\\d+)$");
  private static final Pattern PERMISSION = Pattern.compile("\\[apksim\\] permission request waiting: (.*?) \\(answer");
  private static final Pattern TRANSLATED = Pattern.compile("\\[apksim\\] translated (\\d+) classes");
  private static final String NUM = "-?\\d{1,5}(\\.\\d{1,3})?";
  private static final int MIN_IN_FLIGHT = 2;
  /** Bytes sent and not yet acknowledged, past the first {@link #MIN_IN_FLIGHT} frames: a slow link sees current frames. */
  private static final long IN_FLIGHT_BYTES = 1 << 20;
  static final List<String> DEVICES = List.of("phone", "foldable", "tablet", "desktop", "tv", "watch", "wear", "auto", "xr", "glasses", "watch-small", "watch-large", "pixel-10-pro-fold",
      "galaxy-s25", "galaxy-s25-plus", "galaxy-s25-ultra", "galaxy-a56", "galaxy-z-fold7", "galaxy-z-flip7", "galaxy-z-trifold");

  final String id;
  final Catalog.App app;
  final Map<String, String> options;
  final long started = System.currentTimeMillis();
  private final Serve serve;
  /**
   * The controlling tab's socket. Replaced only by a rejoin after a reload (issue 529, {@link #rejoin}): every use reads
   * the field at that moment, so a message goes to whichever tab controls the session then.
   */
  private volatile WebSocket ws;
  private Process process;
  /** Reads the instance's output, where the data slot is announced: cleanup waits for it to reach the end. */
  private volatile Thread logReader;
  private Writer log;
  /** The last lines of the log, for the tab when the session ends badly. Guarded by this. */
  private final ArrayDeque<String> tail = new ArrayDeque<>();
  private final Crash.Reason crash = new Crash.Reason();
  /** The session ended because the instance died or could not start, not because the tab left or it idled. */
  private volatile boolean abnormal;
  private long lastProgress;
  private Socket control;
  private PrintWriter controlOut;
  private Socket stream;
  /** What to do with each reply the instance owes, in order (control replies come back in the order sent). */
  private final ArrayDeque<Consumer<String>> replies = new ArrayDeque<>();
  volatile long lastInput = System.currentTimeMillis();
  volatile long firstFrameMillis = -1;
  volatile long pid = -1;
  volatile int heapMb = -1;
  volatile int rssMb = -1;
  volatile long framesSent;
  volatile long bytesSent;
  volatile String device;
  /**
   * The kind the instance was launched with (its --device-kind, else what its device's size gives), for a saved session
   * (`apksim beam run` reopens it as it ran), until a tab's `device` command replaces the device and its kind: then null.
   */
  volatile String launchKind;
  private volatile Path dataDir;
  /** `apksim beam`: the slot name (`bm<hex>`) the agent unpacked this session's moved data into, else null. */
  volatile String seedSlot;

  record Takeover(Path file, long until, String network) {}
  private Takeover takeover;
  private volatile boolean replaying;
  private volatile long replayDeadline;
  private CompletableFuture<String> replayReply;  // guarded by this, released by stop()
  private volatile Path replayDir;
  private List<String> replayArgs;

  void takeOver(Takeover t) {
    takeover = t;
    // Before the bundle validates the requested time, allow only the normal launch budget.
    replayDeadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(serve.launchTimeoutSeconds);
    replaying = true;
  }
  /** `apksim beam`: the page's origin, and whether the data slot is kept when the session ends ("Keep on this Mac"). */
  volatile String site;
  /** `apksim beam`: the page's own tag for this setup (a start's `label`, issue 380), saved with the session. */
  volatile String label;
  volatile boolean keep;
  /** Issue 334: the agent's own window owns this session now; the tab's socket closing no longer ends it. */
  volatile boolean detached;
  private final java.util.concurrent.atomic.AtomicBoolean detaching = new java.util.concurrent.atomic.AtomicBoolean();
  /**
   * Issue 181: the saved session this one reopened (its data copied into {@link #seedSlot}), else null; its copy goes
   * back over the saved slot when the session ends. Its `saved/<id>.lock` is held shared meanwhile, so `forget` and the
   * expiry sweep leave it.
   */
  volatile String savedId;
  volatile BeamStore.SavedHold savedLock;
  /** The saved record's `changed` when its copy was made: a write-back over data changed since is refused. */
  volatile long savedChanged;
  /**
   * Issue 221 (serve): the kept session's store id (an HMAC of the tab's `keep=KEY`), held for this session alone, else
   * null; the package its data is kept under (null: nothing is kept when it ends); and what its start found, told to
   * the tab as `d {"kept": ...}` ("off", "busy" without an id).
   */
  volatile String keepId;
  volatile String keepPkg;
  volatile String keptState;
  /** The APK this session launched (a URL-added app's download included, whose catalog entry has no path). */
  volatile Path launchApk;
  /** That APK's SHA-256 and verified signers, read before the instance starts: what the kept data is labelled with. */
  volatile String launchSha;
  volatile List<String> launchSigners;
  private volatile boolean ended;

  /** The session has been told to stop (its instance quits, then its data is erased or kept). */
  boolean ending() {
    return ended;
  }
  /** The running instance's control port, once its output names it; a new one for each launch (an app's restart). */
  private volatile CompletableFuture<Integer> port = new CompletableFuture<>();
  // Frame relay: the newest frame not sent yet, and how many the tab has not acknowledged. Guarded by this.
  // JPEG: at most one frame waits, the newest. H.264: every frame from a keyframe on waits (each needs the one before),
  // and a tab that falls behind drops to the next keyframe, which is then asked for.
  private final ArrayDeque<byte[]> waiting = new ArrayDeque<>();
  private int inFlight;
  private long inFlightBytes;
  /** Send time (nanoTime) and size of each frame in flight, oldest first (acks come back in order). */
  private final java.util.ArrayDeque<long[]> flying = new java.util.ArrayDeque<>();
  /** Recent ack round trips in ms (a ring of 16), and the smoothed interval between the instance's frames in ms. */
  private final double[] ackRtts = new double[16];
  private int ackCount;
  /** Recent WebSocket ping round trips in ms (a ring of 8): the link alone, with no queue of frames to decode behind. */
  private final double[] pingRtts = new double[8];
  private int pingCount;
  /** When the sender last pinged (nanoTime; 0: ping with the next frame). Written by a rejoin too. */
  private volatile long lastProbe;
  /** Pongs for pings sent before this (nanoTime: a rejoin's) are the old tab's link, not the new one's. Guarded by this. */
  private long pingsSince = System.nanoTime();
  /**
   * Starts at 60 fps, not slower: a window sized for a slow app when a drag begins fills at once on a link with delay,
   * and the tab drops to a keyframe (from 100 ms, drags ran at 27-39 fps on 80-150 ms links that carry 95+:
   * docs/internals/serve-and-beam.md "Internet links and warm standbys on Linux").
   */
  private static final double FIRST_FRAME_INTERVAL_MS = 16.7;
  private double frameIntervalMs = FIRST_FRAME_INTERVAL_MS;
  private long lastFrameNanos;
  private boolean dropToKey;
  /**
   * The tab's socket asked for still frames (`still=1`: it can show a PNG): an H.264 frame flagged 2, a settled
   * screen's exact pixels, sent once after the last H.264 frame of it (FrameStream.Stills). The instance's stream asks
   * for them when the session's tab did as it started; a tab that rejoins without asking gets none (they are dropped
   * here, {@link #stillTab}).
   */
  private volatile boolean tabStill;
  /** A still frame that came while frames waited for the tab: sent once they have gone, unless a newer frame comes. Guarded by this. */
  private byte[] asideStill;

  /** A rejoining tab's `still=1` (or its absence), as it takes the session: what it may be sent from then on. */
  private void stillTab(boolean asked) {
    tabStill = asked;
    // The stream of a later launch (a restart) asks as the tab now does.
    if (asked) options.put("still", "1");
    else options.remove("still");
  }
  /** Still frames sent to the tab, and those dropped here (the tab behind, or a newer frame came first). */
  volatile long stillsSent;
  private long stillsDropped;
  /** The stream's video codec ("h264" or "vp9"), or null when JPEG. */
  private volatile String videoCodec;

  private boolean isVideo() {
    return videoCodec != null;
  }

  private String codecName() {
    String c = videoCodec;
    return c != null ? c : "jpeg";
  }
  /**
   * H.264 frames that may wait for the tab before it drops to the next keyframe: ~50 ms at 120 fps. 3 dropped on the
   * burst at the start of a drag on a link with delay, before the window had grown, and each drop also set a pace and
   * cut the bit rate.
   */
  private static final int MAX_WAITING = 6;
  /** Pacing for a tab slower than the app (issue 232). Guarded by this. */
  private Pacer pacer = new Pacer();
  /** Adaptive H.264 bit rate on serve when `--bitrate` was not pinned. Null on beam or with explicit `--bitrate`. Guarded by this. */
  private BitrateAdaptor bitrate;

  Session(Serve serve, String id, Catalog.App app, Map<String, String> options, WebSocket ws) {
    this.serve = serve;
    this.fileKey = serve.beam ? HexFormat.of().formatHex(secureBytes()) : null;
    this.id = id;
    this.app = app;
    // A copy the session updates as the tab changes its settings (trackSetting): a kept session records what it ended with.
    this.options = new java.util.concurrent.ConcurrentHashMap<>(options);
    this.tabStill = "1".equals(options.get("still"));
    // The tab decodes Opus (it probed WebCodecs' AudioDecoder): a list, ranked, of which only opus means anything yet.
    this.audioOpus = java.util.Arrays.asList(options.getOrDefault("audiocodec", "").split(",")).contains("opus");
    this.bitrate = !serve.beam && !serve.bitrateGiven ? new BitrateAdaptor(serve.bitrateKbps) : null;
    // The animation scale the app is launched with (the launcher takes the last --anim-scale), so a first toggle starts from it.
    List<String> launchArgs = app.launch();
    int animScaleIndex = launchArgs.lastIndexOf("--anim-scale");
    if (animScaleIndex >= 0 && animScaleIndex + 1 < launchArgs.size()) {
      String launchScale = launchArgs.get(animScaleIndex + 1);
      if (launchScale.matches("[0-9]+(\\.[0-9]+)?")) this.options.putIfAbsent("animscale", launchScale);
    }
    this.ws = ws;
    ws.onPong = this::ponged;
    // Made whether or not the server shares now: sharing can be turned on while this session runs (Serve.setShare).
    this.viewers = !serve.beam ? new Viewers(id, serve.maxViewers, () -> serve.allowShare, this::askKey, this::viewersChanged) : null;
    // The skin (issue 246): the tab's (checked by Serve; `off` for none), else the app's own --skin.
    String tabSkin = options.get("skin");
    this.skin = "off".equals(tabSkin) ? null : tabSkin != null ? tabSkin : appSkin(app);
    // The tab's device (checked by Serve), else the tab's skin's, else the app's own default (its --device, else its
    // --skin's device), else the phone.
    String own = appDevice(app);
    Skin k = tabSkin != null && !"off".equals(tabSkin) ? Serve.skin(tabSkin) : null;
    this.device = options.getOrDefault("device", k != null ? k.device : own != null ? own : "phone");
  }

  /** The kind a --device value gives by itself, or null when it does not resolve. */
  private static String sizeKind(String spec) {
    try {
      return dev.apksim.DeviceSpec.resolve(spec).kind();
    } catch (RuntimeException e) {
      return null;
    }
  }

  /** The stored skin the session runs with (`--skin` to a serve instance; the page draws its frame), or null. */
  final String skin;

  // ---------------------------------------------------------------- view-only joiners (docs/serve.md "Shared sessions")

  /** This session's viewers (`--allow-share`; none join while the server does not share), or null on a beam agent. */
  final Viewers viewers;
  /** The tab's last `maxfps`, held back while it is low and viewers watch (a hidden tab asks for 1). Guarded by viewers. */
  private String tabMaxFps;

  private static boolean lowFps(String cmd) {
    return Integer.parseInt(cmd.substring(7)) < 30;
  }

  /** The server's sharing was turned off (Serve.setShare): everyone watching is dropped. Never waits on a socket. */
  void shareClosed() {
    if (viewers != null) viewers.close("sharing was turned off");
  }

  /**
   * The tab hears its link's key, or that it has none: after the server's sharing was switched, and after the `i`
   * message, which may have been put together just before a switch. Reads the state as it is now, so the last one
   * sent is right whatever the order.
   */
  void shareChanged() {
    if (viewers == null || ending()) return;
    synchronized (shareTold) {
      ws.sendText(serve.allowShare ? "d {\"share\":" + Http.q(viewers.key()) + ",\"maxViewers\":" + serve.maxViewers + "}" : "d {\"share\":\"\"}");
    }
  }

  private final Object shareTold = new Object();

  /**
   * A viewer joined or left. The tab hears how many watch, and its own frame rate cap stops counting while any do: a
   * presenter who switches tabs (the page then asks for one frame a second) would freeze everyone's picture.
   */
  private void viewersChanged(int n) {
    ws.sendText("d {\"viewers\":" + n + "}");
    synchronized (viewers) {
      if (tabMaxFps != null && lowFps(tabMaxFps) && !ended && controlOut != null) send(n > 0 ? "maxfps 120" : tabMaxFps, null);
    }
  }

  /** The app's own `--skin` (catalog line or URL add, checked by Catalog.launchOptions), if this server has it. */
  static String appSkin(Catalog.App app) {
    List<String> l = app.launch();
    int i = l.lastIndexOf("--skin");
    String name = i >= 0 && i + 1 < l.size() ? l.get(i + 1) : null;
    return name != null && Serve.skin(name) != null ? name : null;
  }

  /** The device size the app's launch options give (`--device`, checked by Catalog.launchOptions), or null. */
  static String appDevice(Catalog.App app) {
    List<String> l = app.launch();
    int i = l.lastIndexOf("--device");  // the last, as the launcher takes it
    if (i >= 0 && i + 1 < l.size()) return l.get(i + 1);
    // As the launcher does: a --skin without --device runs on the skin's device.
    String k = appSkin(app);
    return k == null ? null : Serve.skin(k).device;
  }

  /** The app's own launch options a reopened saved session's recorded setting replaces, and that setting's name. */
  private static final Map<String, String> SAVED_OVER_OWN = Map.of("--appearance", "appearance", "--locale", "locale",
      "--font-scale", "fontscale", "--permissions", "permissions");

  /** Whether a tab may ask for this device: a built-in one, a size serve was given a name for, or the app's own default. */
  static boolean deviceAllowed(Serve serve, Catalog.App app, String name) {
    return DEVICES.contains(name) || serve.deviceSizes.containsKey(name) || name.equals(appDevice(app))
        || Serve.skins().stream().anyMatch(k -> k.device.equals(name))  // a skin's device (issue 246)
        // On a visitor's own Mac, any device a skin may name: a page's server skin starts there on its device.
        || serve.beam && Catalog.skinDevice(name);
  }

  /** What the instance's `--device` and `device` command take for a device name of this session. */
  private String deviceSpec(String name) {
    return serve.deviceSizes.getOrDefault(name, name);
  }

  /** Runs the session until the tab closes, the app exits or it times out. */
  void run() {
    // The tab is watched from the start: closing it while the app downloads or launches ends the session too.
    Thread tab = Thread.ofVirtual().name("serve-tab-" + id).start(() -> {
      // Issue 529: a tab that armed a hold before its socket closed may come back (a reload) within the grace period;
      // its new socket is read here in turn, as is that of a tab a detached session is attached to. Anything else ends
      // the session as before.
      for (WebSocket cur = ws; cur != null; cur = nextTab(cur)) cur.readLoop(this::onMessage);
      stop(null);
    });
    Thread reader = null;
    Thread sender = null;
    try {
      start();
      if (!ended) {
        sender = Thread.ofVirtual().name("serve-send-" + id).start(this::sendFrames);
      }
    } catch (Exception e) {
      logLine("[serve] " + e);
      abnormal = true;
      Process dead;
      synchronized (this) {
        dead = process;
      }
      try {
        // An instance that died before its control port (a crash while starting): say how, as for one that ran.
        if (dead != null && !ended && dead.waitFor(3, TimeUnit.SECONDS)) exited(dead);
      } catch (InterruptedException ie) {
        Thread.currentThread().interrupt();
      }
      if (!ended) stop("error", "could not start: " + e.getMessage());
    }
    try {
      tab.join();
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    }
    reader = frameReader;  // started by launch(): the running instance's
    if (reader != null) reader.interrupt();
    if (sender != null) sender.interrupt();
    stop(null);
  }

  /**
   * The tab thread's socket `closed` has gone: the socket to read next, or null when the session is to end. A detached
   * session waits here without a tab, for as long as its app runs, until a later tab attaches ({@link #attach}); it
   * ends when the app does (the window closing, quit, a crash), by the instance's own exit.
   */
  private WebSocket nextTab(WebSocket closed) {
    // A held session reuses its control socket. The next tab must not inherit a human lock or
    // finish the previous tab's gesture. Order release before anything from its replacement.
    if (tabClaim) {
      lastTouch = null;
      send("claim release", null);
      tabClaim = false;
    }
    WebSocket next = awaitRejoin(closed);
    if (next != null) return next;
    synchronized (this) {
      // Decided with detach's answer under one lock: a tab that closes before `window front` is answered ends the session.
      tabGone = true;
      if (!detached || ended) return null;
    }
    tabLeftDetached();
    synchronized (this) {
      awaitingTab = true;
      notifyAll();
      try {
        while (!ended && rejoined == null) wait();
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
      awaitingTab = false;
      next = rejoined;
      rejoined = null;
      return ended ? null : next;
    }
  }

  /**
   * Issue 334: the detached session's tab has gone. Its frame stream goes with it (so the window's close button closes
   * the window, not just hides it for a viewer), and the session carries on, owned by the window.
   */
  private void tabLeftDetached() {
    logLine("[beam] the tab left; the session carries on in apksim's window");
    System.err.printf("[beam] session %s: the tab left, carried on in the window%n", id);
    synchronized (restartLock) {  // an app's restart under way opens the tab's connections, and closes them itself
      closeTab();
    }
    String touch;
    synchronized (this) {
      touch = lastTouch;
      lastTouch = null;
    }
    liftTouch(touch);
    beamTabFps = null;  // the window runs at its own rate already (windowFps)
    // The window's close button only hides it while a tab watches (closeTab was after that): without this the app would
    // run on with nothing showing it. Nothing is ended by it, so shown again rather than taken for the app's end.
    send("window", r -> {
      if (!r.startsWith("hidden,")) return;  // "hidden (app)" is Cmd+H: its user's own, and the Dock brings it back
      synchronized (windowLock) {
        if (detached && tabGone && !ended) send(SHOW_WINDOW, x -> {});  // unless a tab took it meanwhile
      }
    });
  }

  /** A finger the tab left down (a reload or a close mid-drag) is lifted where it was, as a device would see the touch end. */
  private void liftTouch(String touch) {
    if (touch != null && controlOut != null) send("touch up " + touch.substring(touch.indexOf(' ', 6) + 1), null);
  }

  /** The tab's last `maxfps` (beam), or null. */
  private volatile String beamTabFps;

  private static final String FULL_FPS = "maxfps 120";

  /**
   * The window takes the session (`detach`) or gives it back: the frame rate the tab asked for goes, or comes back. A
   * hidden tab asks for one frame a second, and it may be hidden by the very window that now shows the app.
   */
  private void windowFps(boolean window) {
    String fps = beamTabFps;
    if (fps != null && !fps.equals(FULL_FPS)) send(window ? FULL_FPS : fps, null);
  }

  private volatile boolean tabGone;

  /** Detached, its tab gone and that tab's connections closed: a later tab may attach. Guarded by this. */
  private boolean awaitingTab;
  /** When the window took the session (`detach`), for the page's list. */
  private volatile long detachedAt;

  /** Whether a later tab may attach: detached, with no tab (an app restarting just then keeps it waiting: notAttachable). */
  synchronized boolean attachable() {
    return tabGone && detached && !ended;
  }

  /**
   * Why no tab can attach, or null when one can. The page may be back before its old socket's close has been read (a
   * reload): that is waited for, briefly. So is, longer, a restart of the app's own the last tab left in the middle of.
   */
  synchronized String notAttachable() {
    long from = System.currentTimeMillis();
    try {
      while (!ended && detached && !awaitingTab && System.currentTimeMillis() - from < (tabGone ? 30_000 : 2000)) wait(100);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    }
    return ended ? "the session has ended" : !detached ? "the session is in a tab, not detached"
        : awaitingTab ? null : tabGone ? "the app is restarting: try again in a moment" : "another tab shows this session: close it first";
  }

  /** `GET /beam/detached`: this session as its site's page may list it. */
  String detachedJson() {
    String sha = serve.catalog.buildHash(app.path());
    return "{\"id\":" + Http.q(id) + ",\"app\":" + Http.q(app.name()) + ",\"sha256\":" + Http.q(sha == null ? "" : sha)
        + ",\"device\":" + Http.q(String.valueOf(device)) + (label != null ? ",\"label\":" + Http.q(label) : "")
        + ",\"detachedS\":" + (System.currentTimeMillis() - detachedAt) / 1000 + "}";
  }

  /**
   * A tab takes a detached session back (`/ws?attach=ID&token=TOKEN`): the same running app, its frames in this tab
   * again. As {@link #rejoin}: the upgrade and `info` are written first, null when the tab has it, else why not (nothing
   * written). The caller then greets it ({@link #greetRejoined}) and opens its connections ({@link #openAttached}). The
   * window keeps the session until the tab says `attach`, which it does once it shows the app ({@link #attached}): a tab
   * that fails before that leaves the app where it was. An `ack` does not say so: a page acknowledges a frame it could
   * not decode too, or the stream would stop.
   */
  String attach(WebSocket nw, Map<String, String> asked, Upgrade upgrade, java.util.function.Supplier<String> info) throws IOException {
    WebSocket old;
    synchronized (this) {
      String why = notAttachable();
      if (why != null) return why;
      // The stream is a new one, so it is what this tab can take, not what the last one asked for.
      for (String k : List.of("codec", "audiostream")) {
        if (asked.get(k) != null) options.put(k, asked.get(k));
        else options.remove(k);
      }
      stillTab("1".equals(asked.get("still")));
      viewport = null;
      upgrade.write();  // a failure leaves the session as it was
      nw.sendText(info.get());
      old = takeTab(nw);
      awaitingTab = false;
      tabGone = false;
    }
    synchronized (watchLock) {
      // A new page: it has seen no exchange, and the instance tells its new watcher the ones it remembers.
      watchGen++;
      watchOpted = watchTicker = false;
      watchOn = true;
      watchRing.clear();
      watchPending.clear();
      watchSeq = watchSent = watchTotal = watchErrors = 0;
      watchCountSent = -1;
    }
    old.abort();
    logLine("[beam] a tab attached to the detached session");
    System.err.printf("[beam] session %s: a tab attached%n", id);
    return null;
  }

  /** After {@link #attach} and its greeting: the frame stream and the watchers, opened again for the tab. */
  void openAttached() {
    synchronized (restartLock) {
      if (ended || tabGone || tabOpen) return;  // open: the app restarted itself since the tab came (launch), for this one
      Process instance;
      synchronized (this) {
        instance = process;
      }
      if (firstFrameMillis < 0) launchedAt = System.currentTimeMillis();  // it restarted with no tab: not counted from there
      try {
        openTab(controlPort, instance);
      } catch (IOException e) {
        closeTab();
        if (instance != null && !instance.isAlive()) return;  // its exit ends the session, or launches the app again
        dropTab("could not show the running app: " + e.getMessage());
      }
    }
  }

  /** The tab cannot be served, and the window has the session: the tab hears why and goes, the app runs on. */
  private void dropTab(String why) {
    WebSocket tab = ws;
    logLine("[beam] " + why);
    tab.sendText("x " + why + "; it runs on in apksim's window");
    tab.close("not shown");
  }

  /**
   * Whose the session is, and the `window` command that follows from it, are one step: an app that restarted itself
   * gets its window shown for a detached session just as the attached tab's first frame hides it. Not the session's own
   * lock, which `stop` needs: a command to an app that reads none may block.
   */
  private final Object windowLock = new Object();

  /** The session is the tab's again (its `attach`): the window goes, a closed tab ends it. */
  private void attached() {
    synchronized (windowLock) {
      synchronized (this) {
        if (!detached || ended || tabGone) return;
        lastInput = System.currentTimeMillis();  // before `detached`: the idle limit (tick, no lock) counts again from here
        detached = false;
        detaching.set(false);
      }
      send("window hide", r -> {});
    }
    windowFps(false);
    logLine("[beam] attached: the tab owns the session again");
    System.err.printf("[beam] session %s is its tab's again%n", id);
    ws.sendText("d {\"detached\":null}");
  }

  /**
   * `detach` (issue 334, apksim beam only): the app is shown in apksim's own window (`window front`), kept as with
   * `keep on`, and the session no longer ends when this tab's socket closes. Answered `d {"detached":ID}` or
   * `d {"error":...}`; never passed on to the instance.
   */
  private void detach() {
    if (detached) {
      ws.sendText("d {\"detached\":" + Http.q(id) + "}");
      return;
    }
    if (!detaching.compareAndSet(false, true)) return;
    if (ended || controlOut == null || !tabOpen) {  // the tab's connections too: the tab leaving must find them to close
      detaching.set(false);
      ws.sendText("d {\"error\":\"the app is not running yet\"}");
      return;
    }
    send(SHOW_WINDOW, r -> {
      if (!r.equals("ok")) {
        detaching.set(false);
        ws.sendText("d {\"error\":" + Http.q("no window here: " + r) + "}");
        return;
      }
      synchronized (this) {
        if (ended || tabGone) return;  // the tab left before the answer: the session is ending, nothing to keep
        if (savedId == null) keep = true;  // saved when it ends, as with keep on
        detached = true;
        detachedAt = System.currentTimeMillis();
      }
      windowFps(true);
      logLine("[beam] detached: apksim's window owns the session (kept when it ends)");
      System.err.printf("[beam] session %s detached to apksim's window%n", id);
      ws.sendText("k on");
      ws.sendText("d {\"detached\":" + Http.q(id) + "}");
    });
  }

  /**
   * How a detached session's window is shown: in front. `APKSIM_BEAM_WINDOW=background` in the agent's environment
   * puts it behind the others, for checks only (scripts/beam-check.py), which run while somebody uses the Mac.
   */
  private static final String SHOW_WINDOW = "background".equals(System.getenv("APKSIM_BEAM_WINDOW")) ? "window background" : "window front";

  private void start() throws Exception {
    // An agent whose release was replaced (`brew upgrade` removes the old cask) has no launcher to run: end this
    // session with a reason; the agent exits once idle and launchd starts the new release at the next request (issue 524).
    if (serve.releaseReplaced()) throw new IOException("apksim was upgraded; start again");
    // First of all: a download or a cache warm-up would only fail later, on the same missing launcher.
    // Waits for an added app's download; a closed tab or the idle limit stops the wait (not the shared download).
    Path apk = serve.catalog.file(app, what -> ws.sendText("p " + what), () -> ended);
    if (ended) return;  // the tab left while the APK downloaded
    launchApk = apk;
    // An APK whose cache is being warmed in the background: wait for it (a launch beside it would translate twice).
    serve.warmer.await(app, apk, what -> ws.sendText("p " + what), () -> ended);
    if (ended) return;
    if (!serve.beam) {
      if (takeover != null) prepareReplay(apk);
      else prepareKept(apk);
      // The tab may have left while the APK was read or its kept data unpacked: stop() erased what it saw then, which
      // was not this slot (named just now). It goes here, then its hold (another session may take the key meanwhile:
      // it reads the kept pack, not this copy).
      if (ended) {
        String seed = seedSlot;
        if (seed != null && seed.startsWith("ks")) {
          SlotPack.dropSeed(serve.state, seed, null, this::logLine);
          serve.releaseSeed(seed);
        }
        return;
      }
    }
    Files.createDirectories(serve.logs);
    log = Files.newBufferedWriter(serve.logs.resolve(id + ".log"), StandardCharsets.UTF_8);
    writeLogAccess();
    // Never the owner's saved sign-ins (work/autofill): other people use this instance.
    // Its own data slots (serve-0, serve-1...): --fresh then never empties data an ordinary launch keeps.
    // A default-engine beamed instance has a window, hidden, which "Show in Simulator" brings up (docs/beam.md, phase 3): the same
    // display, a second view of it.
    List<String> cmd = instanceCommand(apk);
    ws.sendText("p launching " + app.name());
    if (viewers != null) viewers.text("p launching " + app.name());
    launch(cmd, null, true);
  }

  private boolean replayCommandAllowed(String cmd) {
    if (check(cmd) != null) return true;
    if (!cmd.startsWith("device ")) return false;
    String device = cmd.substring(7);
    // A size named with --device-size reaches the journal as its spec.
    return deviceAllowed(serve, app, device) || serve.deviceSizes.containsValue(device);
  }

  /** Runs after admission under --max. The copy and its private slot belong only to this new session. */
  private void prepareReplay(Path apk) throws Exception {
    ws.sendText("p Restoring the recording");
    Path dir = serve.createReplayDir(id);
    try {
      replayArgs = dev.apksim.ReplayPlan.hosted(takeover.file(), apk, dir, takeover.until(), takeover.network(),
          this::replayCommandAllowed);
      int spec = replayArgs.indexOf("--device");
      if (spec >= 0) device = replayArgs.get(spec + 1);
      Path data = dir.resolve("checkpoint/data.zip");
      if (Files.isRegularFile(data)) {
        seedSlot = serve.seedFrom(data, apk, "ks", n -> {}, n -> {});
        try {
          Files.deleteIfExists(data);
        } catch (IOException ignored) {
          // Removed with the plan at the end.
        }
      }
      synchronized (this) {
        if (!ended) replayDir = dir;
      }
    } finally {
      if (replayDir == null) serve.dropReplayDir(dir);
    }
  }

  /** Do not show the trip to the selected frame or mix live input with the journal. */
  private void awaitReplay() throws Exception {
    // The first command can wait for a cold Application.onCreate. tick() bounds the whole wait, even
    // if the instance stops reading its control socket. Never queue a second poll behind a slow one.
    replayDeadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(takeover.until() + serve.launchTimeoutSeconds * 1000L);
    ws.sendText("p Replaying to +" + takeover.until() + " ms");
    while (!ended) {
      CompletableFuture<String> answer = new CompletableFuture<>();
      synchronized (this) {
        if (ended) return;
        replayReply = answer;
      }
      send("replay", answer::complete);
      String status = answer.get();
      if (ended) return;
      if (status.startsWith("replay: matched;")) {
        lastInput = System.currentTimeMillis();
        replaying = false;
        ws.sendText("r replay complete, live input enabled");
        return;
      }
      if (!status.startsWith("replay: starting;") && !status.startsWith("replay: running;")) {
        throw new IOException("the replay could not reach the selected time");
      }
      Thread.sleep(50);
    }
  }

  /** Whether the app runs in the ART engine here (`--engine art`, the server's or the app's own). */
  private boolean art() {
    return deviceSerial() == null && serve.art(app.launch());
  }

  /** The instance's command line: the launcher, what the session and its app ask for, the APK. */
  private List<String> instanceCommand(Path apk) throws Exception {
    List<String> cmd;
    if (deviceSerial() != null) {
      // Issue 626: a real device's screen and input, through a bridge that serves the instance's own protocol.
      cmd = deviceCommand(apk);
      ws.sendText("p connecting to the device " + deviceSerial());
    } else {
      cmd = new ArrayList<>(List.of(serve.launcher.toString()));
      boolean defaultBeam = serve.beam && !serve.artBeam();
      if (art()) cmd.addAll(List.of("--engine", "art"));
      cmd.addAll(defaultBeam ? List.of("--window", "hidden") : List.of("--headless"));
      // ART keeps a launch's data in memory. Its optional slot images are not beam's directory slots.
      if (serve.artBeam()) cmd.addAll(List.of("--no-autofill", "--control", "auto"));
      // A session whose data came from the server (phase 5) runs in the slot the agent unpacked it into, not a fresh one.
      else if (seedSlot != null) cmd.addAll(List.of("--no-autofill", "--data-slots", seedSlot, "--control", "auto"));
      else cmd.addAll(List.of("--fresh", "--no-autofill", "--data-slots", serve.home, "--control", "auto"));
      cmd.addAll(List.of("--device", deviceSpec(device)));
      String appearance = options.get("appearance");
      if ("dark".equals(appearance) || "light".equals(appearance)) cmd.addAll(List.of("--appearance", appearance));
      String locale = options.get("locale");
      if (locale != null && locale.matches("[a-z]{2,3}(-[A-Z]{2})?")) cmd.addAll(List.of("--locale", locale));
      String font = options.get("fontscale");
      if (font != null && font.matches("[0-2](\\.\\d{1,2})?")) cmd.addAll(List.of("--font-scale", font));
      String perms = options.getOrDefault("permissions", "ask");
      if (perms.equals("grant") || perms.equals("deny")) cmd.addAll(List.of("--permissions", perms));
      if (serve.noNetwork) cmd.add("--no-network");
      if (inspecting() && !app.launch().contains("--network-inspect")) cmd.add("--network-inspect");
      if (inspecting() && serve.beam) cmd.add(FORWARD_MARKER);  // its forward rules are sent by this agent (issue 426)
      if (inspecting() && serve.inspectMaxRules != dev.apksim.net.Inspector.MAX_RULES) cmd.addAll(List.of("--network-inspect-rules", String.valueOf(serve.inspectMaxRules)));
      // The report button's recording (docs/pr-preview.md) holds the last five minutes: the rings keep that long (default 120 s).
      if (serve.allowRec && !serve.beam && !app.launch().contains("--rec-window")) cmd.addAll(List.of("--rec-window", "300"));
      if (serve.moveSharedData) cmd.add("--move-shared-data");
      // A beamed instance starts from its build's caches the agent kept (translated classes, its APK cache entry), which
      // it cannot write; what it makes goes to its own out folder, moved into that cache once it has exited (beamCaches).
      String build = defaultBeam ? serve.catalog.buildHash(app.path()) : null;
      if (build != null) cmd.addAll(List.of("--jvm", "-Dapksim.beamBuildCache=" + serve.beamCache(build)));
      // And may read the translated classes of earlier builds of this app from this site, signed by the same key (issue 578).
      if (build != null) cmd.addAll(serve.beamSiblingArgs(build, site, app.path()));
      // A beam session records by default (`apksim beam config rec`; input alone costs little), so the person who finds a
      // bug has something to save (`rec save`) and replay (scripts/replay-adb.py). The app's own options may choose.
      List<String> own = app.launch();
      if (defaultBeam && serve.store != null && !own.contains("--rec") && !"off".equals(serve.store.config.rec())) {
        cmd.addAll(List.of("--rec", serve.store.config.rec()));
      }
      // A crash's bundle goes where `rec save` ones do, under an id of its own, so the tab can download it (issue 516).
      // Only where recordings are allowed: the bundle holds the app's network calls and logs.
      if (!serve.artBeam() && (serve.beam || serve.allowRec)) {
        cmd.addAll(List.of("--rec-crash-id", crashRid));
        if (!serve.beam) cmd.addAll(List.of("--rec-crash-dir", recDir().toString()));
      }
      // The session's skin on its own device decides the kind (its own, or what the size gives), as the device chosen
      // decides the size: this server's skin (the agent's on a Mac), or the page's skin this endpoint lacks (`kind`).
      Skin chosen = skin != null ? Serve.skin(skin) : null;
      boolean pageKind = skin == null && options.get("kind") != null && device.equals(options.get("device"));
      boolean skinKind = chosen != null && device.equals(chosen.device) || pageKind;
      // The app's own (catalog line or URL add), checked by Catalog.launchOptions; its --device is the default above.
      for (int i = 0; i < own.size(); i++) {
        if (own.get(i).equals("--device") || own.get(i).equals("--engine")) i++;
        else if (own.get(i).equals("--skin")) i++;  // the session's skin, below
        // The app's own --device-kind goes with its own --device (Serve.skinAsDevice adds the pair): not with another
        // device, nor where the session's skin decides (a kind generated from another skin of that device included).
        else if (own.get(i).equals("--device-kind") && (!device.equals(appDevice(app)) || skinKind)) i++;
        // A reopened saved session (issue 181) starts as it was saved: what it recorded (in options) wins over the
        // app's own defaults, as `apksim beam run` puts them.
        else if (savedId != null && i + 1 < own.size() && SAVED_OVER_OWN.containsKey(own.get(i)) && options.containsKey(SAVED_OVER_OWN.get(own.get(i)))) i++;
        // The agent's own marker for a start with "adb": true (issue 397): an adb device on loopback, as `apksim --adb auto`
        // by hand, only while this Mac's owner allows it; the launcher never sees the marker.
        else if (own.get(i).equals(ADB_MARKER)) {
          if (wantsAdb()) cmd.addAll(List.of("--adb", "auto"));
        }
        else if (own.get(i).equals("--rec") && i + 1 < own.size() && own.get(i + 1).equals("off")) i++;  // off: no recorder
        else cmd.add(own.get(i));
      }
      // A build with a 4 KB-aligned library the loader would refuse here (issue 171): a Linux serve runs it (4 KB pages),
      // its catalog need not say --move-shared-data, and the beamed app would exit at its first loadLibrary. The agent
      // adds the flag itself; it changes only how such libraries are mapped, and the instance is in the beam sandbox.
      if (defaultBeam) {
        SharedDataLibs.addFlag(cmd, apk, build, app.name(), line -> {
          System.err.println(line);
          logLine(line);
        });
      }
      // The skin's cutout and corners for the app (issue 246). Not to a beamed instance: its sandbox reads nothing in the
      // home folder, the skin store included; the page draws the frame either way.
      if (skin != null && !serve.beam) cmd.addAll(List.of("--skin", skin));
      // A beamed instance gets the skin's kind instead (a custom-size watch skin is a watch), which needs no skin store.
      // Each skin-derived kind only with its own device: another device the session runs on keeps its own kind.
      String kind = null;
      if (chosen != null && serve.beam && skinKind) kind = chosen.kind;
      else if (pageKind) kind = options.get("kind");  // the page's skin's
      if (kind != null) cmd.addAll(List.of("--device-kind", kind));
      int lk = cmd.lastIndexOf("--device-kind");
      launchKind = lk >= 0 && lk + 1 < cmd.size() ? cmd.get(lk + 1) : sizeKind(deviceSpec(device));
      if (replaying) cmd.addAll(replayArgs);
      if (takeover != null && (takeover.network().equals("recorded") || replaying && takeover.network().equals("handoff"))) {
        // A later app restart keeps recorded networking without replaying the journal again.
        cmd.addAll(dev.apksim.ReplayPlan.recordedNetwork(replayDir));
      }
      cmd.add(apk.toString());
      ws.sendText("d {\"skin\":" + (skin == null ? "null" : Http.q(skin)) + ",\"device\":" + Http.q(device) + "}");
    }
    return cmd;
  }

  /**
   * Starts the instance and connects to it: its control port from its output, the command and stream connections, and
   * the watchers. {@code restart}: what an app that restarted its process keeps (APKSIM_RESTART: its data slot), else
   * null. {@code first}: the session's first launch, which also does what the link asked (its deep link).
   */
  private void launch(List<String> cmd, String restart, boolean first) throws Exception {
    ProcessBuilder pb = new ProcessBuilder(cmd).redirectInput(ProcessBuilder.Redirect.from(new java.io.File("/dev/null")))
        .redirectErrorStream(true);
    // Where the JVM writes a crash report (hs_err_pid<N>.log), found and removed by exited(). A beamed instance may not
    // read or write the agent's folders: the state folder's tmp (its report goes to its scratch, -XX:ErrorFile).
    if (serve.beam) Files.createDirectories(serve.state.resolve("tmp"));  // a fresh state folder has none yet
    pb.directory(serve.beam ? serve.state.resolve("tmp").toFile() : serve.logs.toFile());
    serve.instanceEnvironment(pb);
    if (deviceSerial() != null) pb.environment().put("APKSIM_BRIDGE_TOKEN", bridgeToken);
    // An app that restarts its own process exits, and this session starts it again (restart(); issue 658).
    pb.environment().remove("APKSIM_RESTART");
    if (deviceSerial() == null) pb.environment().put("APKSIM_RELAUNCH", "session");
    if (restart != null) pb.environment().put("APKSIM_RESTART", restart);
    CompletableFuture<Integer> port = this.port = new CompletableFuture<>();
    // Under the lifecycle lock: a stop() that came first (idle while a configured URL downloaded) must not leave a
    // process it never saw.
    Process started;
    // exitLock first, as exited() takes them: this process's exit is its own to explain.
    synchronized (exitLock) {
      synchronized (this) {
        if (ended) throw new IOException("the session ended before the app started");
        exitHandled = false;
        restartAsked = false;
        slotSeen = false;
        started = process = pb.start();
      }
    }
    logReader = Thread.ofVirtual().name("serve-log-" + id).start(() -> readLog(started, port));
    started.onExit().thenRun(() -> {
      if (!ended) Thread.ofVirtual().start(() -> exited(started));
    });
    int p = port.get(serve.launchTimeoutSeconds, TimeUnit.SECONDS);
    // ART announces its port after Application.onCreate. Only our cold-launched child may own it.
    if (serve.artBeam() && listenerPid(p) != started.pid()) throw new IOException("could not verify the ART control port");
    control = connect(p);
    // The instance's identity for what serve or the agent does to its process and files (ending it, a beamed one's
    // caches): the process the kernel says listens on its control port, which Main opens before any app code runs.
    // Never what it prints: the app's own output could name another process.
    instancePid = serve.artBeam() ? started.pid() : listenerPid(p);
    if (instancePid <= 0 && !System.getProperty("os.name", "").startsWith("Mac")) {
      // Neither lsof nor /proc answered: without a standby the launcher execs the JVM, so the process started here is
      // the instance itself (with one it is the client, which stands in for it until it exits).
      Process launched;
      synchronized (this) {
        launched = process;
      }
      if (launched != null) instancePid = launched.pid();
    }
    Thread.ofVirtual().name("serve-replies-" + id).start(this::readReplies);
    // First what the link asked for (its deep link, its orientation), then what the tab sent meanwhile, in order: a
    // rotation or deep link chosen during startup comes after the link's and stays.
    List<Map.Entry<String, Consumer<String>>> todo = new ArrayList<>();
    todo.add(Map.entry("stats", this::onStats));
    if ("1".equals(options.get("logcat")) && logcatAllowed()) todo.add(Map.entry("logcat on", r -> {}));
    String open = first ? options.get("open") : null;  // the link's deep link, once: a restarted app starts at its launcher
    if (open != null && check("open " + open) != null) todo.add(Map.entry("open " + open, r -> ws.sendText("r open: " + r)));
    String orientation = options.get("orientation");
    if ("landscape".equals(orientation) || "portrait".equals(orientation)) todo.add(Map.entry("rotate " + orientation, r -> {}));
    synchronized (replies) {
      controlOut = new PrintWriter(new java.io.OutputStreamWriter(control.getOutputStream(), StandardCharsets.UTF_8), true);
      // A hidden tab's one frame a second, asked for before the app was up: not while anyone watches (viewersChanged
      // sends it when the last viewer leaves).
      if (viewers != null && viewers.count() > 0) early.removeIf(e -> e.getKey().startsWith("maxfps ") && lowFps(e.getKey()));
      // Inspector rules the tab sent meanwhile go before everything (issue 445): the instance answers them on the
      // connection's own thread, but reads one line at a time, and `stats` waits for Host's loop, which runs only after
      // the app's first activity has started. Taken here, with controlOut set, so none can arrive behind `stats`.
      List<Map.Entry<String, Consumer<String>>> rules = new ArrayList<>();
      for (Iterator<Map.Entry<String, Consumer<String>>> it = early.iterator(); it.hasNext(); ) {
        Map.Entry<String, Consumer<String>> e = it.next();
        if (e.getKey().startsWith("network rule ") || e.getKey().startsWith("network detail ")) {
          rules.add(e);
          it.remove();
        }
      }
      // Issue 710: what the app's last instance held, before anything else: the new process's first requests meet it.
      // Worked out by restartLocked (no file read under this lock).
      Map.Entry<String, Consumer<String>> k = restart != null ? pendingKept : null;
      pendingKept = null;
      if (k != null) rules.add(0, k);
      todo.addAll(0, rules);
      todo.addAll(early);
      early.clear();
      for (Map.Entry<String, Consumer<String>> e : todo) {
        replies.add(e.getValue());
        controlOut.println(e.getKey());
      }
    }
    if (fileKey != null) ws.sendText("f " + fileKey);  // the key its file requests carry (beam)
    if (replaying) {
      awaitReplay();
      if (ended) return;
    }
    controlPort = p;
    // A detached session whose app restarted with no tab there: a tab that attaches opens them itself, as it wants them
    // (openAttached, held off by restartLock until this launch is over).
    if (!(detached && tabGone)) openTab(p, started);
  }

  /** The tab's connections to the instance (openTab) are open, or being closed with it. */
  private volatile boolean tabOpen;

  /**
   * What a tab needs of the running instance, each on a connection of its own: its frames, and what the session watches
   * for it. Opened as the instance starts, and again for a tab a detached session is attached to (under restartLock).
   */
  private void openTab(int p, Process instance) throws IOException {
    Socket frames = stream = connect(p);
    // Video (VP9 / H.264) when the tab can decode it and serve allows it; the instance answers which.
    String wantedCodec = serve.negotiateCodec(options.get("codec"));
    String ask = !wantedCodec.isEmpty() ? " " + wantedCodec + " " + streamBitrateKbps() : "";
    // Still frames (flag 2) when the tab can show them: after the bit rate, where an older instance ignores the word.
    if (!ask.isEmpty() && "1".equals(options.get("still"))) ask += " still";
    // bars: the tab shows the frames and nothing over them, so the instance draws the system bars into them (issue 738).
    frames.getOutputStream().write(("stream " + serve.quality + ask + " bars\n").getBytes(StandardCharsets.US_ASCII));
    if (inspecting()) watchNetwork(p);
    if (serve.beam && app.launch().contains("--tab-relay")) watchRelay(p);
    if (serve.beam && inspecting() && deviceSerial() == null) watchForward(p);  // a device's bridge sends forwards itself: it is no sandbox
    watchLinks(p);
    if ("1".equals(options.get("audiostream"))) watchAudio(p);
    frameReader = Thread.ofVirtual().name("serve-frames-" + id).start(() -> readFrames(instance, frames));
    tabOpen = true;
  }

  /**
   * Closes what {@link #openTab} opened, for a detached session without a tab (under restartLock). The link watch goes
   * too: with one, the instance leaves a sign-in link it cannot follow itself to a tab that is not there. Each field is
   * cleared, which is how a reader still working through lines it had buffered knows that it is not the tab's any more.
   */
  private void closeTab() {
    tabOpen = false;
    streamReady = false;
    Socket[] open = {stream, netwatch, fwdwatch, relaywatch, hostwatch};
    stream = netwatch = fwdwatch = relaywatch = hostwatch = null;
    for (Socket s : open) closeQuietly(s);  // relaywatch: no tab answers the app's requests any more, they get their 502 now
    synchronized (audioLock) {
      closeQuietly(audiowatch);
      audiowatch = null;
    }
    synchronized (this) {
      videoCodec = null;
      lastJpeg = null;
      waiting.clear();
      asideStill = null;
    }
  }

  // ---------------------------------------------------------------- the app's sound for the tab (issue 532)

  private volatile Socket audiowatch;
  private static final java.util.regex.Pattern AUDIO_CHUNK = java.util.regex.Pattern.compile("u [0-9]{10,18} [0-9]{1,9} [0-9]{3,6} [1-8] [A-Za-z0-9+/=]{4,40000}");
  // One Opus packet (at most 1275 bytes, RFC 6716) of one or two channels, decoded at 48 kHz.
  private static final java.util.regex.Pattern OPUS_PACKET = java.util.regex.Pattern.compile("o [0-9]{10,18} [0-9]{1,9} 48000 [12] [A-Za-z0-9+/=]{4,1800}");
  /** Whether the tab takes the sound as Opus (`audiocodec=opus` at the start, `audio codec opus|pcm` later). */
  private volatile boolean audioOpus;
  /** Orders what is written to [audiowatch]: its request line, then `stream` and `codec` lines (the tab's thread, a rejoin). */
  private final Object audioLock = new Object();

  /**
   * What the `i` message says of sound: "stream" where this session's tab can have it (asked for with `audio=stream`
   * at the start, or later with `audio stream on`), "off" where the app was launched with `--audio off`.
   */
  String audioStreamState() {
    if (deviceSerial() != null) return "off";  // issue 626: the device's own sound is not carried yet
    // A Mac's tracks play on CoreAudio, the Linux image's run on a virtual clock (issue 545): both are copied. Not with --audio off.
    List<String> l = app.launch();
    int i = l.lastIndexOf("--audio");
    return i >= 0 && i + 1 < l.size() && l.get(i + 1).equals("off") ? "off" : "stream";
  }

  /**
   * The app's AudioTracks' output, for this session's tab alone (a viewer's socket is never given it): the instance's
   * `audiowatch` connection (AudioTap) sends `u PRESENTED_US TRACK RATE CHANNELS BASE64` lines (16-bit PCM), or for a
   * tab that takes Opus `o PRESENTED_US TRACK 48000 CHANNELS BASE64` lines (one packet each) where the instance has an
   * encoder, passed on as text messages while a tab holds the session. `audio stream off|on` from the tab stops and
   * starts the copying, `audio codec opus|pcm` switches what it is sent as.
   */
  private void watchAudio(int port) {
    synchronized (audioLock) {
      if (audiowatch != null || ended) return;
      try {
        // The request line goes out before the socket is published: a `codec` line written by audioStreamCommand (under
        // the same lock) then always follows it, never comes ahead of it.
        Socket s = connect(port);
        try {
          s.getOutputStream().write(("audiowatch" + (audioOpus ? " opus" : "") + "\n").getBytes(StandardCharsets.US_ASCII));
        } catch (IOException e) {
          closeQuietly(s);
          throw e;
        }
        audiowatch = s;
        Thread.ofVirtual().name("serve-audio-" + id).start(() -> {
          try (BufferedReader r = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.US_ASCII))) {
            String first = r.readLine();
            if (first == null || !first.equals("ok audiowatch")) {
              closeQuietly(s);
              return;
            }
            for (String line; (line = r.readLine()) != null; ) {
              if (s != audiowatch) return;  // closed with its tab: not the next one's sound
              if (held() || ended) continue;  // no tab: the sound has no one to reach
              // An `o` line only while the tab takes Opus: one encoded before the instance read `codec pcm` (a switch, a
              // rejoining page that asks for no Opus) is dropped here, not sent to a page that cannot play it.
              if (AUDIO_CHUNK.matcher(line).matches() || audioOpus && OPUS_PACKET.matcher(line).matches()) ws.sendText(line);
            }
          } catch (IOException e) {
            // the instance went away
          }
        });
      } catch (IOException e) {
        logLine("[serve] the app's sound is not streamed: " + e);
      }
    }
  }

  /** A rejoining tab's `audiocodec` (or its absence): the sound goes on as it takes it. */
  void audioCodecTab(String codecs) {
    boolean opus = codecs != null && java.util.Arrays.asList(codecs.split(",")).contains("opus");
    if (opus != audioOpus) audioStreamCommand(opus ? "audio codec opus" : "audio codec pcm");
  }

  private void audioStreamCommand(String text) {
    synchronized (audioLock) {
      if (text.startsWith("audio codec ")) audioOpus = text.endsWith(" opus");  // for a watch started later too
      Socket s = audiowatch;
      if (s == null) {
        // Not asked for at the start: the first `audio stream on` begins it (a new listener starts on).
        int p = controlPort;
        if (text.endsWith("stream on") && p > 0 && audioStreamState().equals("stream")) watchAudio(p);
        return;
      }
      try {
        s.getOutputStream().write((text.substring(6) + "\n").getBytes(StandardCharsets.US_ASCII));
      } catch (IOException e) {
        // the instance went away
      }
    }
  }

  // ---------------------------------------------------------------- links the app opens in a browser (issue 336)

  private volatile Socket hostwatch;
  private static final java.util.regex.Pattern LINK = java.util.regex.Pattern.compile("o (https?://\\S{1,4000})(?: ([a-zA-Z][a-zA-Z0-9+.-]*:\\S{0,4000}))?");

  /**
   * A web link the app opened outside itself (a Custom Tab, an OAuth SDK's sign-in page): the instance has no browser,
   * so its `hostwatch` connection names the link (`o URL [REDIRECT]`, HostLinks) and the tab gets
   * `d {"link": URL, "redirect": REDIRECT}`. The page shows it for its user to open, and for a sign-in a box whose
   * address comes back as `open URL`, which a tab may send anyway. Nothing is opened by the server.
   */
  private void watchLinks(int port) {
    try {
      Socket s = hostwatch = connect(port);
      s.getOutputStream().write("hostwatch\n".getBytes(StandardCharsets.US_ASCII));
      Thread.ofVirtual().name("serve-links-" + id).start(() -> {
        try (BufferedReader r = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.UTF_8))) {
          String first = r.readLine();
          if (first == null || !first.equals("ok hostwatch")) {
            closeQuietly(s);
            return;
          }
          for (String line; (line = r.readLine()) != null; ) {
            java.util.regex.Matcher m = LINK.matcher(line);
            if (!m.matches() || s != hostwatch) continue;
            ws.sendText("d {\"link\":" + Http.q(m.group(1)) + ",\"redirect\":" + (m.group(2) == null ? "null" : Http.q(m.group(2))) + "}");
          }
        } catch (IOException e) {
          // the instance went away
        }
      });
    } catch (IOException e) {
      logLine("[serve] links the app opens are not shown: " + e);
    }
  }

  // ---------------------------------------------------------------- the tab relay (docs/beam.md, issue 276)

  private volatile Socket relaywatch;
  /** The longest `y` line taken from the tab: 512 KB of body as base64, and headers. */
  private static final int RELAY_LINE_MAX = 1 << 20;  // the WebSocket's cap; the instance refuses bodies over 512 KB itself (502)

  /**
   * The app's requests to the page's own site: the instance's `relaywatch` connection carries `y ID {json}` lines, passed
   * on to the tab as text messages (a page answers them with the cookies of its sign-in), and the tab's `y` answers
   * come back the same way. The agent looks at no path: what to answer is the page's decision.
   */
  private void watchRelay(int port) throws IOException {
    Socket s = relaywatch = connect(port);
    s.getOutputStream().write("relaywatch\n".getBytes(StandardCharsets.US_ASCII));
    Thread.ofVirtual().name("serve-relay-" + id).start(() -> {
      try (BufferedReader r = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.UTF_8))) {
        String first = r.readLine();
        if (first == null || !first.equals("ok relaywatch")) {
          logLine("[beam] tab relay: " + first);
          closeQuietly(s);
          return;
        }
        for (String line; (line = r.readLine()) != null; ) {
          // The instance sends none over its own limit (TabRelay.MAX_LINE, under this one): nothing is dropped here.
          if (line.length() <= RELAY_LINE_MAX && line.startsWith("y ") && s == relaywatch) ws.sendText(line);
        }
      } catch (IOException e) {
        // the instance went away
      }
    });
  }

  /** The tab's `y ID {json}` to the instance, if this session asked for the relay and the line is one. */
  private void relayAnswer(String text) {
    Socket s = relaywatch;
    // Anything with a request's id goes on, as one line (JSON may have line breaks between its tokens): the instance
    // answers what it cannot use (not JSON, a body over the limit) with 502 for that request. Dropped here, the app
    // would wait out the 504. A message is at most the WebSocket's 1 MiB.
    if (s == null || text.length() > RELAY_LINE_MAX || !text.matches("(?s)y [0-9]{1,18} .*")) return;
    text = text.replace('\n', ' ').replace('\r', ' ');
    try {
      synchronized (s) {
        s.getOutputStream().write((text + "\n").getBytes(StandardCharsets.UTF_8));
      }
    } catch (IOException e) {
      // the instance went away
    }
  }

  // ---------------------------------------------------------------- forward rules sent by the agent (issue 426)

  /** The launch option the agent adds for a session that runs the inspector: its forwards are sent from here (`ForwardLink`). */
  static final String FORWARD_MARKER = "--forward-link";
  private volatile Socket fwdwatch;
  private static final int FORWARD_BODY_MAX = 4 * 1024 * 1024;

  /**
   * A forward rule's request, sent for a beam instance whose sandbox cannot reach this Mac's loopback: the instance's
   * `fwdwatch` connection carries `q ID {json}` (method, url, headers, body in base64), and its answer goes back the same
   * way. Whatever rule the page set, the target is checked here against the owner's list (`apksim beam config
   * forward-allow`, read at each request), and redirects are not followed, so a target cannot lead the agent anywhere
   * the owner did not name. That list is the only gate: the agent does not ask which rules the page set. The page's own tab never sees the request: it reads the exchange in the inspector as for any.
   */
  private void watchForward(int port) throws IOException {
    Socket s = fwdwatch = connect(port);
    s.getOutputStream().write("fwdwatch\n".getBytes(StandardCharsets.US_ASCII));
    Thread.ofVirtual().name("serve-forward-" + id).start(() -> {
      try (BufferedReader r = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.UTF_8))) {
        String first = r.readLine();
        if (first == null || !first.equals("ok fwdwatch")) {
          logLine("[beam] forward link: " + first);
          closeQuietly(s);
          return;
        }
        // The instance is not trusted with this process's memory or threads: a line over the limit ends the link (its
        // forwards then fail with a 502 each), and beyond FORWARDS_IN_FLIGHT at once a request is refused, not queued.
        for (String line; (line = readCapped(r, FORWARD_LINE_MAX)) != null; ) {
          String l = line;
          if (!forwardsInFlight.tryAcquire()) {
            java.util.regex.Matcher m = FORWARD_LINE.matcher(l.length() > 64 ? l.substring(0, 64) + " " : l);
            if (m.lookingAt()) forwardReply(s, "q " + m.group(1) + " {\"error\":\"too many forwards in flight (" + FORWARDS_IN_FLIGHT + ")\"}");
            continue;
          }
          Thread.ofVirtual().name("serve-forward-req-" + id).start(() -> {
            try {
              forwardRequest(s, l);
            } finally {
              forwardsInFlight.release();
            }
          });
        }
        closeQuietly(s);
      } catch (IOException e) {
        // the instance went away
      }
    });
  }

  /** A request's body as base64 and its head at most: longer, the link is closed. */
  private static final int FORWARD_LINE_MAX = (FORWARD_BODY_MAX / 3 + 1) * 4 + 256 * 1024;
  /** Forwards one session's instance may have the agent sending at once (each holds its bodies in memory). */
  private static final int FORWARDS_IN_FLIGHT = 8;
  private final java.util.concurrent.Semaphore forwardsInFlight = new java.util.concurrent.Semaphore(FORWARDS_IN_FLIGHT);
  private static final java.util.regex.Pattern FORWARD_LINE = java.util.regex.Pattern.compile("(?s)q ([0-9]{1,18}) (.*)");

  /** A line of at most `max` characters (without its line break), null at the end of the stream or for a longer line. */
  private static String readCapped(BufferedReader r, int max) throws IOException {
    StringBuilder b = new StringBuilder();
    for (int c; (c = r.read()) >= 0; ) {
      if (c == '\n') return b.toString();
      if (b.length() >= max) return null;
      if (c != '\r') b.append((char) c);
    }
    return null;
  }

  private void forwardReply(Socket s, String reply) {
    try {
      synchronized (s) {
        s.getOutputStream().write((reply.replace('\n', ' ').replace('\r', ' ') + "\n").getBytes(StandardCharsets.UTF_8));
      }
    } catch (IOException e) {
      // the instance went away
    }
  }

  private void forwardRequest(Socket s, String line) {
    java.util.regex.Matcher m = FORWARD_LINE.matcher(line);
    if (!m.matches()) return;
    String reply;
    try {
      if (!(Json.parse(m.group(2)) instanceof Map<?, ?> q)) throw new IOException("not an object");
      String method = q.get("method") instanceof String x ? x : "", url = q.get("url") instanceof String x ? x : "";
      if (!method.matches("[A-Za-z]{3,10}")) throw new IOException("bad method");
      if (!forwardAllow().allows(url)) {
        throw new IOException("the target is not under a prefix this Mac's owner allowed (apksim beam config forward-allow)");
      }
      List<String[]> headers = new ArrayList<>();
      if (q.get("headers") instanceof List<?> hl) {
        for (Object o : hl) if (o instanceof List<?> p && p.size() == 2) headers.add(new String[] {String.valueOf(p.get(0)), String.valueOf(p.get(1))});
      }
      String b64 = q.get("body") instanceof String x ? x : "";
      if (b64.length() > (FORWARD_BODY_MAX / 3 + 1) * 4) throw new IOException("a request body over " + FORWARD_BODY_MAX + " bytes");
      byte[] body = b64.isEmpty() ? null : java.util.Base64.getDecoder().decode(b64);
      if (body != null && body.length > FORWARD_BODY_MAX) throw new IOException("a request body over " + FORWARD_BODY_MAX + " bytes");
      dev.apksim.net.ForwardSend.Result res = dev.apksim.net.ForwardSend.send(method, url, headers, body, FORWARD_BODY_MAX);
      StringBuilder b = new StringBuilder("q ").append(m.group(1)).append(" {\"status\":").append(res.status()).append(",\"headers\":[");
      boolean first = true;
      for (String[] h : res.headers()) {
        if (!first) b.append(',');
        first = false;
        b.append('[').append(Http.q(h[0])).append(',').append(Http.q(h[1])).append(']');
      }
      reply = b.append("],\"body\":\"").append(java.util.Base64.getEncoder().encodeToString(res.body())).append("\"}").toString();
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      return;
    } catch (IOException | RuntimeException e) {
      String why = (e.getMessage() == null ? e.getClass().getSimpleName() : e.getMessage()).replaceAll("[^\\x20-\\x7e]", " ");
      reply = "q " + m.group(1) + " {\"error\":" + Http.q(why) + "}";
    }
    forwardReply(s, reply);
  }

  // ---------------------------------------------------------------- the network inspector (docs/pr-preview.md)

  private volatile Socket netwatch;

  /**
   * Whether this session runs the network inspector: the server's `--inspect-network`, on the agent its owner's
   * `inspect-network on`. Those are the default (issue 389): a session that said no (`/ws?inspect=0`, a start's
   * `"inspect": false`, kept as `--no-network-inspect` in its launch) runs without it, and so with no network engine.
   */
  boolean inspecting() {
    if (serve.artBeam()) return false;
    // Issue 707: on a real device only for a start that asked while this Mac's owner allows it (the agent's own marker).
    if (deviceSerial() != null) return app.launch().contains(DEVICE_INSPECT);
    if (serve.beam) return serve.store != null && !serve.store.config.inspectNetwork().equals("off")
          && !app.launch().contains("--no-network-inspect")
          && (serve.store.config.inspectNetwork().equals("on") || app.launch().contains("--network-inspect"));
    return "1".equals(options.get("inspect")) || serve.inspectNetwork && !"0".equals(options.get("inspect"));
  }

  /**
   * Whether this session's tab may turn the app's `android.util.Log` output on (`logcat on|off`, `/ws?logcat=1`; issue 554): it then
   * goes to the instance's stderr, which is the session's log. Always on a visitor's own Mac (the log is read from there by the page
   * that started the session), on a server only with `--allow-logcat`.
   */
  boolean logcatAllowed() {
    return serve.beam || serve.allowLogcat;
  }

  /** Whether a session could have the inspector (issue 371): the page offers the switch only where it works. */
  boolean inspectAllowed() {
    if (serve.artBeam()) return false;
    if (deviceSerial() != null) return serve.store != null && serve.store.devicesInspectNow();
    if (serve.beam) return serve.store != null && !serve.store.config.inspectNetwork().equals("off");
    return serve.inspectNetwork || serve.inspectOptional;
  }

  /**
   * The flight recorder channels a beam session starts with (the app's own `--rec`, else the agent's `rec`); null when it
   * records nothing. Known before the instance starts, as the page is told with the session's first message.
   */
  String recChannels() {
    if (!serve.beam || serve.artBeam() || deviceSerial() != null) return null;  // no flight recorder on a device (issue 626)
    List<String> own = app.launch();
    int at = own.indexOf("--rec");
    String c = at >= 0 && at + 1 < own.size() ? own.get(at + 1) : serve.store != null ? serve.store.config.rec() : "off";
    return c.equals("off") ? null : c;
  }

  /** The inspector's event stream from the instance, to the tab as `n e {json}`: its own control connection. */
  private void watchNetwork(int port) throws IOException {
    Socket s = netwatch = connect(port);
    s.getOutputStream().write("netwatch\n".getBytes(StandardCharsets.US_ASCII));
    Thread.ofVirtual().name("serve-netwatch-" + id).start(() -> {
      try (BufferedReader r = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.UTF_8))) {
        String first = r.readLine();
        if (first == null || !first.equals("ok netwatch")) {
          ws.sendText("n x " + Http.q(String.valueOf(first)));
          closeQuietly(s);
          return;
        }
        for (String line; (line = r.readLine()) != null; ) {
          // The instance cuts a long URL itself (Inspector.URL_SHOWN): an event is a few KB, at most about 20 KB escaped.
          if (line.length() < 40_000 && line.startsWith("{") && s == netwatch) netEvent(line);
        }
      } catch (IOException e) {
        // the instance went away
      }
    });
  }

  // ---------------------------------------------------------------- the inspector-only socket (issue 497)

  /** The control port of the running instance, 0 until it is up. */
  private volatile int controlPort;

  /** Inspector-only sockets (`/ws?inspect=ID`): no frames, so none of them is a viewer or the tab. */
  private final java.util.Set<Outbox> inspectors = java.util.concurrent.ConcurrentHashMap.newKeySet();

  /** At most this many inspector-only sockets a session (a page opens one; a second window or a reload may briefly add one). */
  static final int MAX_INSPECTORS = 4;

  /**
   * A second WebSocket for this session's network inspector alone, on the caller's thread (its connection's) until it
   * closes or the session ends. The socket gets what the inspector sends, as the tab does (`n e {json}`, the remembered
   * events first: it is its own `netwatch` connection to the instance, which replays them to each watcher) and may send
   * `inspect rule ...` and `inspect detail ID`, answered to it (`n r ...`) as on the tab's socket; nothing else is read
   * from it and no frame is ever sent to it. Closing it never ends the session; the session ending sends it `e` and `x`
   * as the tab, and closes it. An embedding page puts the inspector in a window of its own and so keeps its list's work
   * off the thread that acks the stream's frames.
   * Everything written to it goes through its own outbox thread: a stalled inspector window never holds up the reply
   * reader or the ping thread the tab shares, and one more than {@link #OUTBOX_MAX} messages behind is dropped.
   */
  void inspectorSocket(WebSocket sock) {
    Outbox box = new Outbox(sock);
    String refusal = null;
    synchronized (this) {  // with stop()'s `ended`: a socket is either told by endInspectors or refused here
      if (ended) refusal = "x the session has ended";
      else if (replaying) refusal = "x wait for replay to finish before inspecting";
      else if (!inspecting()) refusal = "r refused: inspect (this session runs without the network inspector)";
      else if (inspectors.size() >= MAX_INSPECTORS) refusal = "x too many inspector sockets on this session (" + MAX_INSPECTORS + ")";
      else inspectors.add(box);
    }
    if (refusal != null) {
      sock.sendText(refusal);
      sock.close("refused");
      return;
    }
    java.util.concurrent.atomic.AtomicReference<Socket> nw = new java.util.concurrent.atomic.AtomicReference<>();
    // The instance may still be starting (the APK downloading, the app launching): waited for on a thread of its own, so
    // this one reads the socket meanwhile and sees a client that leaves.
    Thread.ofVirtual().name("serve-inspector-" + id).start(() -> {
      try {
        long until = System.currentTimeMillis() + serve.launchTimeoutSeconds * 1000L;
        while (controlPort == 0 && !ending() && !sock.closed() && System.currentTimeMillis() < until) Thread.sleep(50);
        if (ending() || sock.closed()) return;  // endInspectors tells an ending session's sockets
        if (controlPort == 0) {
          box.send("x the session did not start in time");
          box.closeAfter("not started");
          return;
        }
        Socket s = connect(controlPort);
        nw.set(s);
        if (sock.closed()) {  // it left while this connected: the finally may have run before nw was set
          closeQuietly(s);
          return;
        }
        s.getOutputStream().write("netwatch\n".getBytes(StandardCharsets.US_ASCII));
        try (BufferedReader r = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.UTF_8))) {
          String first = r.readLine();
          if (first == null || !first.equals("ok netwatch")) {
            box.send("n x " + Http.q(String.valueOf(first)));
            return;
          }
          for (String line; (line = r.readLine()) != null && !sock.closed(); ) {
            if (line.length() < 40_000 && line.startsWith("{")) box.send("n e " + line);
          }
        }
        // The instance dropped this watcher (it fell behind) or went away: said, rather than a socket that goes quiet.
        if (!ending() && !sock.closed()) box.send("n x \"the inspector's event stream ended\"");
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      } catch (IOException e) {
        if (!ending() && !sock.closed()) box.send("x could not reach the session's inspector: " + e.getMessage());
      }
    });
    try {
      sock.readLoop(t -> {
        if (t.startsWith("inspect ")) inspectCommand(t, box::send);
        else if (!t.equals("t") && !t.startsWith("t ")) box.send("r refused: " + (t.length() > 40 ? t.substring(0, 40) + "..." : t));
      });
    } finally {
      // An ending session's endInspectors says why and closes it: leave that its time before this closes it first.
      for (int i = 0; ending() && !box.done() && i < 60; i++) {
        try {
          Thread.sleep(50);
        } catch (InterruptedException e) {
          Thread.currentThread().interrupt();
          break;
        }
      }
      inspectors.remove(box);
      closeQuietly(nw.get());
      box.closeAfter("closed");
    }
  }

  /** The most messages an inspector socket's outbox holds; past that the client is not reading and is dropped. */
  static final int OUTBOX_MAX = 2000;

  /** One inspector socket's writes, in order, on a thread of its own. */
  private static final class Outbox {
    final WebSocket sock;
    private final java.util.concurrent.LinkedBlockingQueue<Runnable> queue = new java.util.concurrent.LinkedBlockingQueue<>(OUTBOX_MAX);
    private volatile boolean done;

    Outbox(WebSocket sock) {
      this.sock = sock;
      Thread.ofVirtual().name("serve-inspector-out").start(() -> {
        try {
          while (!done) {
            Runnable r = queue.poll(500, TimeUnit.MILLISECONDS);
            if (r != null) r.run();
            else if (sock.closed()) done = true;
          }
        } catch (InterruptedException e) {
          Thread.currentThread().interrupt();
        }
      });
    }

    boolean done() {
      return done || sock.closed();
    }

    private void put(Runnable r) {
      if (done) return;
      if (!queue.offer(r)) {  // not reading: dropped, as a viewer that falls behind is
        done = true;
        sock.abort();
      }
    }

    void send(String text) {
      put(() -> sock.sendText(text));
    }

    void ping() {
      put(sock::ping);
    }

    /** Closes it once what is queued is written, and drops the connection if that has not happened in two seconds. */
    void closeAfter(String why) {
      put(() -> {
        sock.close(why.length() > 60 ? why.substring(0, 60) : why);
        done = true;
      });
      Thread.ofVirtual().start(() -> {
        try {
          Thread.sleep(2000);
        } catch (InterruptedException e) {
          Thread.currentThread().interrupt();
        }
        if (!done) {
          done = true;
          sock.abort();
        }
      });
    }
  }

  /** The session is ending: every inspector-only socket hears why, as the tab does, and is closed. Never waits on a socket. */
  private void endInspectors(String reason, String why) {
    String text = why == null ? "the session has ended" : why;
    for (Outbox w : inspectors) {
      w.send("e " + Crash.endJson(reason == null ? "other" : reason, text, null));
      w.send("x " + text);
      w.closeAfter(text);
    }
  }

  // Watching (issue 498): a tab that sends `inspect watch on|off` opts into batches and can mute the per-exchange messages.
  // Events are numbered here as they arrive (the instance's ids are taken before its lock, so they can arrive out of order),
  // and `watchSent` is the highest number the tab has been sent, so `watch on` sends each kept event at most once.
  private record NetEvent(long seq, String line) {}
  private final Object watchLock = new Object();
  private boolean watchOpted, watchOn = true, watchTicker;
  /** Counts the tabs that attached: the ticker of the one before ends. */
  private volatile int watchGen;
  private final ArrayDeque<NetEvent> watchRing = new ArrayDeque<>();  // the last 300 events, for `watch on`
  private final ArrayDeque<NetEvent> watchPending = new ArrayDeque<>();
  private long watchSeq, watchSent, watchTotal, watchErrors, watchCountSent = -1, watchCountAt;

  private static final int WATCH_KEEP = 300, WATCH_BATCH_MS = 250, WATCH_COUNT_MS = 1000, WATCH_BATCH_CHARS = 200_000;
  private static final Pattern WATCH_FAILED = Pattern.compile(",\"error\":|,\"status\":(0|[45][0-9]{2}),");

  /** One event from the instance: sent as `n e` as before, unless the tab opted into watching (then counted, kept and batched). */
  private void netEvent(String line) {
    synchronized (watchLock) {
      NetEvent ev = new NetEvent(++watchSeq, line);
      watchTotal++;
      if (WATCH_FAILED.matcher(line).find()) watchErrors++;
      watchRing.addLast(ev);
      if (watchRing.size() > WATCH_KEEP) watchRing.removeFirst();
      if (!watchOpted) {
        watchSent = ev.seq();
        ws.sendText("n e " + line);
      } else if (watchOn && !tabGone && !ended) {
        watchPending.addLast(ev);
        if (watchPending.size() > WATCH_KEEP) watchPending.removeFirst();
      }
    }
  }

  /** `inspect watch on|off`: the first one makes this socket's exchanges batched (`n b [..]` every 250 ms); off sends `n c {"total","errors"}` at most once a second. */
  private void watchCommand(String t) {
    String mode = t.strip();
    boolean on = mode.equals("inspect watch on");
    if (!on && !mode.equals("inspect watch off")) {
      ws.sendText("r refused: usage: inspect watch on|off");
      return;
    }
    synchronized (watchLock) {
      watchOpted = true;
      watchOn = on;
      watchPending.clear();
      if (on) {  // the backlog the tab has not been sent, once; then each batch carries what arrived since
        for (NetEvent e : watchRing) if (e.seq() > watchSent) watchPending.addLast(e);
      } else {
        watchCountSent = -1;
      }
      if (!watchTicker) {
        watchTicker = true;
        int gen = watchGen;
        Thread.ofVirtual().name("serve-netwatch-batch-" + id).start(() -> watchTick(gen));
      }
    }
  }

  private void watchTick(int gen) {
    try {
      while (!ended && !tabGone && gen == watchGen) {
        Thread.sleep(WATCH_BATCH_MS);
        List<NetEvent> out = null;
        String count = null;
        synchronized (watchLock) {
          if (gen != watchGen) return;
          long now = System.currentTimeMillis();
          if (watchOn) {
            if (!watchPending.isEmpty()) {
              out = new ArrayList<>(watchPending);
              watchPending.clear();
              watchSent = out.get(out.size() - 1).seq();  // pending is in arrival order
            }
          } else if (watchTotal != watchCountSent && now - watchCountAt >= WATCH_COUNT_MS) {
            watchCountSent = watchTotal;
            watchCountAt = now;
            count = "n c {\"total\":" + watchTotal + ",\"errors\":" + watchErrors + "}";
          }
        }
        if (count != null) ws.sendText(count);
        // One message holds up to ~200 KB of events, so a long backlog is a few.
        for (int i = 0; out != null && i < out.size(); ) {
          StringBuilder b = new StringBuilder("n b [");
          int n = 0;
          while (i < out.size() && (n == 0 || b.length() + out.get(i).line().length() < WATCH_BATCH_CHARS)) {
            if (n++ > 0) b.append(',');
            b.append(out.get(i++).line());
          }
          ws.sendText(b.append(']').toString());
        }
      }
    } catch (InterruptedException e) {
      // ending
    }
  }

  private static final String URL_CHARS = "[A-Za-z0-9._~:/?#\\[\\]@!$&'()*+,;=%-]";

  private static final String RULE_METHOD = "\\*|[A-Za-z]{3,10}", RULE_STATUS = "0|[2-5][0-9]{2}|patch", RULE_LATENCY = "[0-9]{1,5}",
      RULE_TYPE = "-|[A-Za-z0-9.+/;=_-]{1,100}", RULE_BODY = "-|[A-Za-z0-9+/]{1,699052}={0,2}", RULE_HEADERS = "-|[A-Za-z0-9+/]{1,4096}={0,2}";

  /**
   * `inspect rule add METHOD PATTERN STATUS LATENCY_MS TYPE BODY64 [HEADERS64] | set JSON | remove ID | clear | list` and
   * `inspect detail ID` from the tab, when the server runs with `--inspect-network`: checked here, passed on as the instance's
   * `network rule ...` and `network detail ID`, answered as `n r VERB {json}`. Nothing names a file; a body is base64 text, a
   * pattern a few URL characters. HEADERS64 is base64 of `Name: value` lines. `set` takes an array of `{"method", "pattern",
   * "status", "latencyMs", "type", "body" (base64), "headers": [[name, value]...]}` (all but the pattern optional) and
   * replaces every rule with those, in that order, at once; the answer is the new list.
   * A STATUS of `forward` (TYPE `-`, the body field the target URL in base64; in a set, a `"forward": URL` field) makes a forward
   * rule, only to a target under one of the server's `--inspect-forward-allow` prefixes: answered `n r rule error: ...` otherwise,
   * and nothing reaches the instance. A STATUS of `patch` (issue 373; TYPE `-`, BODY64 a JSON merge patch; in a set, a
   * `"patch": "JSON text"` field) merges the real server's JSON answer with that patch; it reaches only the app's own server,
   * so it needs no allow-list.
   */
  private void inspectCommand(String t, Consumer<String> to) {
    if (!inspecting()) {
      to.accept("r refused: inspect (" + (serve.beam ? "this session runs without the network inspector (/beam/start \"inspect\": true asks for it, false declines it; this Mac's owner allows it with apksim beam config inspect-network optional)"
          : "this session runs without the network inspector (/ws?inspect=1 asks for it, inspect=0 declines it; the server allows it with --inspect-network optional)") + ")");
      return;
    }
    String[] w = t.strip().split(" ");
    String cmd = null, verb = w.length > 1 ? w[1] : "";
    if (t.length() > 800_000) cmd = null;
    else if (t.strip().matches("inspect rule (clear|list)") || t.strip().matches("inspect rule remove [0-9]{1,9}")) cmd = "network " + t.strip().substring(8);
    else if (t.strip().matches("inspect detail [0-9]{1,18}")) cmd = "network " + t.strip().substring(8);
    else if ((w.length == 9 || w.length == 10) && w[1].equals("rule") && w[2].equals("add") && w[3].matches(RULE_METHOD) && w[4].matches(URL_CHARS + "{1,300}")
        && w[5].matches(RULE_STATUS) && w[6].matches(RULE_LATENCY) && w[7].matches(RULE_TYPE) && w[8].matches(RULE_BODY)
        && (w.length == 9 || w[9].matches(RULE_HEADERS))) {
      cmd = "network " + t.strip().substring(8);
      verb = "rule";
    } else if (t.strip().startsWith("inspect rule set ")) {
      try {
        cmd = ruleSet(t.strip().substring("inspect rule set ".length()));
      } catch (IOException | RuntimeException e) {
        // What is wrong with the set, as the instance would say it of one rule: the tab shows it, and no rule changed.
        to.accept("n r rule error: " + e.getMessage());
        return;
      }
      verb = "rule";
    }
    else if (w.length == 9 && w[1].equals("rule") && w[2].equals("add") && w[3].matches("\\*|[A-Za-z]{3,10}") && w[4].matches(URL_CHARS + "{1,300}")
        && w[5].equals("forward") && w[6].matches("[0-9]{1,5}") && w[7].matches("-|rebase") && w[8].matches("[A-Za-z0-9+/]{1,2668}={0,2}")) {
      String target;
      try {
        target = new String(java.util.Base64.getDecoder().decode(w[8]), java.nio.charset.StandardCharsets.UTF_8);
      } catch (IllegalArgumentException e) {
        target = "";
      }
      if (!forwardAllow().allows(target)) {
        to.accept("n r rule error: " + forwardRefusal());
        return;
      }
      cmd = "network " + t.strip().substring(8);
      verb = "rule";
    }
    if (cmd == null) {
      to.accept("r refused: " + (t.length() > 40 ? t.substring(0, 40) + "..." : t));
      return;
    }
    lastInput = System.currentTimeMillis();
    String kind = verb.equals("detail") ? "detail" : "rule";
    Consumer<String> track = ruleTracker(cmd);
    send(cmd, r -> {
      track.accept(r);
      to.accept("n r " + kind + " " + r);
    });
  }

  // ---------------------------------------------------------------- rules kept across an app's restart (issue 710)

  private static final java.util.regex.Pattern RULE_ID = java.util.regex.Pattern.compile("\\{\"id\":([0-9]{1,9}),\"method\"");
  /** The inspector's rules as the session last made them, id (the instance's) to the seven words `network rule set` takes. Guarded by itself. */
  private final java.util.LinkedHashMap<Integer, String> ruleModel = new java.util.LinkedHashMap<>();

  /** Whether a restarted app gets the rules and logcat state its tab set (`/ws?keeprules=0` declines). */
  private boolean keepsRules() {
    return !"0".equals(options.get("keeprules"));
  }

  /** The words of the rules in a `network rule add|set` line, seven each (headers `-` when none). */
  private static List<String> ruleWords(String cmd) {
    String[] w = cmd.split(" ");
    List<String> out = new ArrayList<>();
    if (cmd.startsWith("network rule add ") && (w.length == 9 || w.length == 10)) {
      out.add(String.join(" ", Arrays.copyOfRange(w, 3, w.length)) + (w.length == 9 ? " -" : ""));
    } else if (cmd.startsWith("network rule set ") && w.length >= 4 && w[3].matches("[0-9]{1,4}") && w.length == 4 + 7 * Integer.parseInt(w[3])) {
      for (int i = 4; i < w.length; i += 7) out.add(String.join(" ", Arrays.copyOfRange(w, i, i + 7)));
    }
    return out;
  }

  /** What to do with the instance's answer to a rule command so {@link #ruleModel} follows the rules it holds. */
  private Consumer<String> ruleTracker(String cmd) {
    if (!cmd.startsWith("network rule ")) return r -> {};
    String[] w = cmd.split(" ");
    String sub = w.length > 2 ? w[2] : "";
    switch (sub) {
      case "add" -> {
        List<String> words = ruleWords(cmd);
        return r -> {
          java.util.regex.Matcher m = RULE_ID.matcher(r);
          if (words.size() == 1 && m.find()) synchronized (ruleModel) {
            ruleModel.put(Integer.parseInt(m.group(1)), words.get(0));
          }
        };
      }
      case "set" -> {
        List<String> words = ruleWords(cmd);
        return r -> modelSet(words, r);
      }
      case "remove" -> {
        return r -> {
          if (r.equals("ok") && w.length == 4) synchronized (ruleModel) {
            ruleModel.remove(Integer.parseInt(w[3]));
          }
        };
      }
      case "clear" -> {
        return r -> {
          if (r.equals("ok")) synchronized (ruleModel) {
            ruleModel.clear();
          }
        };
      }
      default -> {
        return r -> {};
      }
    }
  }

  /** The answer to a `set` (the new list, ids in order) makes the model those rules; an error leaves it. */
  private void modelSet(List<String> words, String reply) {
    if (!reply.startsWith("[")) return;
    java.util.regex.Matcher m = RULE_ID.matcher(reply);
    List<Integer> ids = new ArrayList<>();
    while (m.find()) ids.add(Integer.parseInt(m.group(1)));
    if (ids.size() != words.size()) return;
    synchronized (ruleModel) {
      ruleModel.clear();
      for (int i = 0; i < ids.size(); i++) ruleModel.put(ids.get(i), words.get(i));
    }
  }

  /**
   * The rules to give a restarted app's new instance before its first activity starts: one `network rule set` of the
   * model (ids are new, and hits start from 0), forwards checked against what may be forwarded to now. Null when there
   * is nothing to keep. {@code kept} gets the number.
   */
  private volatile Map.Entry<String, Consumer<String>> pendingKept;

  private Map.Entry<String, Consumer<String>> keptRules() {
    List<String> words;
    synchronized (ruleModel) {
      words = new ArrayList<>(ruleModel.values());
    }
    List<String> use = new ArrayList<>();
    for (String w : words) {
      String[] f = w.split(" ");
      if (f.length == 7 && f[2].equals("forward")) {
        String target;
        try {
          target = new String(java.util.Base64.getDecoder().decode(f[5]), StandardCharsets.UTF_8);
        } catch (IllegalArgumentException e) {
          continue;
        }
        if (!forwardAllow().allows(target)) continue;
      }
      use.add(w);
    }
    if (use.isEmpty()) {
      synchronized (ruleModel) {
        ruleModel.clear();
      }
      return null;
    }
    String cmd = "network rule set " + use.size() + " " + String.join(" ", use);
    return Map.entry(cmd, r -> {
      if (r.startsWith("[")) {
        modelSet(use, r);
        ws.sendText("n r rule " + r);  // the tab's list has the old instance's ids: this is the new one
      } else {
        logLine("[serve] the rules were not kept across the app's restart: " + r);
        synchronized (ruleModel) {
          ruleModel.clear();
        }
      }
    });
  }

  /** The targets a forward rule may name now: the server's list, or on the agent the owner's, read from the config at each use. */
  private ForwardAllow forwardAllow() {
    return serve.beam && serve.store != null ? serve.store.forwardAllowNow() : serve.inspectForwardAllow;
  }

  /** Why a forward target is refused: the reason, never the target back (what the tab sent is the tab's, and the line stays short). */
  private String forwardRefusal() {
    return "forward target not allowed (" + (serve.beam ? (forwardAllow().isEmpty() ? "this Mac's owner allows none: apksim beam config forward-allow URL_PREFIX"
        : "not under one of the prefixes this Mac's owner allowed")
        : serve.inspectForwardAllow.isEmpty() ? "the server allows none: --inspect-forward-allow URL_PREFIX" : "not under one of the server's --inspect-forward-allow prefixes") + ")";
  }

  /** `inspect rule set JSON` as the instance's `network rule set COUNT ...`: every field checked as `add` checks it. */
  private String ruleSet(String json) throws IOException {
    if (!(Json.parse(json) instanceof List<?> rules)) throw new IOException("rule set takes a JSON array of rules");
    if (rules.size() > serve.inspectMaxRules) throw new IOException("at most " + serve.inspectMaxRules + " rules");
    StringBuilder b = new StringBuilder("network rule set ").append(rules.size());
    int n = 0;
    for (Object o : rules) {
      String at = "rule " + ++n + ": ";
      if (!(o instanceof Map<?, ?> r)) throw new IOException(at + "not an object");
      // A field of the wrong kind or a name that is not a rule's (latency for latencyMs) is refused, not read as left out:
      // a rule that silently lost its method would answer every method.
      for (Map.Entry<?, ?> f : r.entrySet()) {
        String k = String.valueOf(f.getKey());
        if (!RULE_FIELDS.contains(k)) throw new IOException(at + "no field \"" + (k.length() > 30 ? k.substring(0, 30) + "..." : k) + "\" (" + String.join(", ", RULE_FIELDS) + ")");
        if (List.of("method", "pattern", "type", "body", "forward", "patch").contains(k) && !(f.getValue() instanceof String)) throw new IOException(at + k + " is a string");
      }
      String method = r.get("method") instanceof String s ? s : "*", pattern = r.get("pattern") instanceof String s ? s : "",
          type = r.get("type") instanceof String s && !s.isEmpty() ? s : "-", body = r.get("body") instanceof String s && !s.isEmpty() ? s : "-";
      String status = ruleInt(r.get("status")), latency = ruleInt(r.get("latencyMs"));
      if (!method.matches(RULE_METHOD)) throw new IOException(at + "the method is * or a name such as GET");
      if (!pattern.matches(URL_CHARS + "{1,300}")) throw new IOException(at + "the pattern is 1-300 URL characters");
      if (r.get("patch") instanceof String patch) {
        // A patch rule (issue 373): the server's answer is the one patched, so it has no status, type, body or headers of its own.
        for (String k : List.of("status", "type", "body", "headers", "forward", "rebase")) if (r.containsKey(k)) throw new IOException(at + "a patch rule has no " + k);
        if (latency == null || !latency.matches(RULE_LATENCY)) throw new IOException(at + "latencyMs is 0-60000");
        byte[] bytes = patch.getBytes(StandardCharsets.UTF_8);
        if (bytes.length == 0 || bytes.length > 512 * 1024) throw new IOException(at + "a patch is JSON text of at most 512 KB");
        b.append(' ').append(method).append(' ').append(pattern).append(" patch ").append(latency).append(" - ")
            .append(java.util.Base64.getEncoder().encodeToString(bytes)).append(" -");
        continue;
      }
      if (r.containsKey("rebase") && !(r.get("forward") instanceof String)) throw new IOException(at + "rebase belongs to a forward rule");
      if (r.get("forward") instanceof String target) {
        // A forward rule (issue 363): the upstream's answer is the answer, so it has no status, type, body or headers of its own.
        for (String k : List.of("status", "type", "body", "headers")) if (r.containsKey(k)) throw new IOException(at + "a forward rule has no " + k);
        if (latency == null || !latency.matches(RULE_LATENCY)) throw new IOException(at + "latencyMs is 0-60000");
        if (r.containsKey("rebase") && !(r.get("rebase") instanceof Boolean)) throw new IOException(at + "rebase is true or false");
        boolean rebase = Boolean.TRUE.equals(r.get("rebase"));
        if (rebase && target.indexOf('?') >= 0) throw new IOException(at + "a rebase target has no query: the app's query is the request's");
        if (!forwardAllow().allows(target)) throw new IOException(at + forwardRefusal());
        b.append(' ').append(method).append(' ').append(pattern).append(" forward ").append(latency).append(rebase ? " rebase " : " - ")
            .append(java.util.Base64.getEncoder().encodeToString(target.getBytes(StandardCharsets.UTF_8))).append(" -");
        continue;
      }
      if (status == null || !status.matches(RULE_STATUS)) throw new IOException(at + "a status is 200-599, or 0 to keep the server's answer");
      if (latency == null || !latency.matches(RULE_LATENCY)) throw new IOException(at + "latencyMs is 0-60000");
      if (!type.matches(RULE_TYPE)) throw new IOException(at + "a content type is letters, digits and . + / ; = _ -");
      if (!body.matches(RULE_BODY)) throw new IOException(at + "a body is base64, at most 512 KB");
      StringBuilder hs = new StringBuilder();
      if (r.get("headers") instanceof List<?> list) {
        for (Object h : list) {
          if (!(h instanceof List<?> pair) || pair.size() != 2 || !(pair.get(0) instanceof String name) || !(pair.get(1) instanceof String value)) {
            throw new IOException(at + "headers are [name, value] pairs");
          }
          String why = dev.apksim.net.Inspector.headerProblem(name, value);
          if (why != null) throw new IOException(at + why);
          hs.append(name).append(": ").append(value).append('\n');
        }
        if (list.size() > dev.apksim.net.Inspector.RULE_HEADERS_MAX) throw new IOException(at + "at most " + dev.apksim.net.Inspector.RULE_HEADERS_MAX + " headers");
      } else if (r.get("headers") != null) {
        throw new IOException(at + "headers are [name, value] pairs");
      }
      b.append(' ').append(method).append(' ').append(pattern).append(' ').append(status).append(' ').append(latency).append(' ').append(type).append(' ').append(body)
          .append(' ').append(hs.isEmpty() ? "-" : java.util.Base64.getEncoder().encodeToString(hs.toString().getBytes(StandardCharsets.ISO_8859_1)));
    }
    return b.toString();
  }

  private static final List<String> RULE_FIELDS = List.of("method", "pattern", "status", "latencyMs", "type", "body", "headers", "forward", "rebase", "patch");

  /** A rule's whole number (JSON numbers are doubles here), 0 when left out; null when it is anything else. */
  private static String ruleInt(Object v) {
    if (v == null) return "0";
    if (!(v instanceof Double d) || d < 0 || d > 100_000 || d != Math.rint(d)) return null;
    return String.valueOf(d.intValue());
  }

  /** The instance ended by itself: why, from its log (the whole of it is read first) and the JVM's crash report. */
  private void exited(Process p) {
    // One handler at a time: the instance's onExit callback and a start that failed because it died both come here, and
    // the second must wait for the first (which takes the crash report and ends the session) rather than race it.
    synchronized (exitLock) {
      if (exitHandled) return;
      synchronized (this) {
        if (p != process) return;  // an instance before an app's restart: its exit was that restart
      }
      exitHandled = true;
      long exitNanos = System.nanoTime();
      joinLog();
      // The line counts only for the exit it announces: an app that printed it earlier and ended some other way
      // (its window closed, a crash, an exit of its own) is explained as any other.
      boolean restarting = restartAsked && exitNanos - restartAskedNanos < RESTART_EXIT_NANOS;
      if (!restarting || replaying || ended || handingOff || deviceSerial() != null || app.launch().contains("--no-relaunch-on-exit")) {
        explainExit(p);
        return;
      }
    }
    restart(p);
  }

  /** What ends an instance's restart line when this session is to start the next (dev.apksim.Restarts.SESSION_MARK). */
  private static final String RESTART_MARK = "; the session launches it again";
  /** The running instance said its app is restarting its process. Its output's to say: all it gets is a new launch. */
  private volatile boolean restartAsked;
  private volatile long restartAskedNanos;
  /** How long after its restart line an instance's exit is still that restart (it exits at once; the log is read live). */
  private static final long RESTART_EXIT_NANOS = 3_000_000_000L;
  /** One restart at a time, to its end: the next instance's own restart waits for this launch's connections. */
  private final Object restartLock = new Object();
  /** The running instance's data slot line has been read (the first counts; later ones may be the app's own). */
  private volatile boolean slotSeen;
  /** When the running instance was launched: the session's start, or its app's last restart. */
  private volatile long launchedAt = started;
  private volatile Thread frameReader;
  /** When the app's last restarts were. Guarded by restartLock. */
  private final ArrayDeque<Long> restarts = new ArrayDeque<>();
  private volatile int restartCount;

  /**
   * The app restarted its own process (issue 658: a start of one of its activities, then System.exit or killProcess;
   * the instance said so and exited). A device starts a new process; so does this: a new instance with the session's
   * options as they are now, in the same data slot, for the same tab and viewers, whose connections stay open. The tab
   * hears `d {"restart": N}` now and the usual first-frame line when the app is back; what it set over the socket
   * since the start that a launch option does not carry is kept by the session (the inspector's rules, logcat: issue 710) or is its to send again. More than three
   * restarts within a minute, or a launch that fails, end the session saying so.
   */
  private void restart(Process old) {
    synchronized (restartLock) {
      restartLocked(old);
    }
  }

  private void restartLocked(Process old) {
    if (ended) return;
    long now = System.currentTimeMillis();
    while (!restarts.isEmpty() && now - restarts.peek() > 60_000) restarts.poll();
    if (restarts.size() >= 3) {
      abnormal = true;
      stop("other", "the app restarted its process " + (restarts.size() + 1) + " times within a minute");
      return;
    }
    restarts.add(now);
    int n = ++restartCount;
    logLine("[serve] the app restarted its process: launching it again (restart " + n + ")");
    System.err.printf("[serve] session %s: %s restarted its process, launching it again (restart %d)%n", id, app.name(), n);
    try {
      Map.Entry<String, Consumer<String>> kept = inspecting() && keepsRules() ? keptRules() : null;
      pendingKept = kept;
      int keptRules = kept == null ? 0 : Integer.parseInt(kept.getKey().split(" ")[3]);
      boolean keptLogcat = "1".equals(options.get("logcat")) && logcatAllowed();
      ws.sendText("d {\"restart\":" + n + (keptRules > 0 || keptLogcat ? ",\"kept\":{\"rules\":" + keptRules + ",\"logcat\":" + keptLogcat + "}" : "") + "}");
      if (viewers != null) viewers.text("p restarting " + app.name());
      // The instance's connections ended with it. Commands it owed an answer get one; those sent from now wait for the
      // next instance (send() keeps them while there is no control connection).
      List<Consumer<String>> owed;
      synchronized (replies) {
        controlOut = null;
        owed = new ArrayList<>(replies);
        replies.clear();
      }
      for (Consumer<String> c : owed) {
        try {
          c.accept("error: the app restarted its process");
        } catch (RuntimeException e) {
          // a reply's handler of the instance that has gone
        }
      }
      controlPort = 0;
      tabOpen = false;
      streamReady = false;
      for (Socket s : new Socket[] {control, stream, netwatch, relaywatch, fwdwatch, hostwatch}) closeQuietly(s);
      synchronized (audioLock) {  // watchAudio's lock: one it is opening to the old instance is closed here too
        closeQuietly(audiowatch);
        audiowatch = null;  // watchAudio opens one per instance
      }
      synchronized (this) {
        waiting.clear();
        asideStill = null;
        dropToKey = false;
        notifyAll();
      }
      // A warm launch's JVM is not the process that exited (the launcher's client was): it holds the data slot until
      // it has gone, and a beamed one's caches are moved only then.
      long jvm = instancePid;
      if (jvm > 0) {
        ProcessHandle.of(jvm).ifPresent(h -> {
          try {
            h.onExit().get(10, TimeUnit.SECONDS);
          } catch (Exception e) {
            // the next instance waits for the slot itself
          }
        });
      }
      if (serve.beam) {
        keepBeamRecordings();
        beamCaches();
      }
      instancePid = -1;
      adbPort = 0;
      firstFrameMillis = -1;
      launchedAt = System.currentTimeMillis();
      Path slot = dataDir;
      String name = slot == null ? null : slot.getFileName().toString();
      String keeps = name != null && name.matches("[a-z][a-z0-9]{0,15}-[0-9]{1,6}") ? "slot=" + name : null;
      launch(instanceCommand(launchApk), keeps, false);
      // Issue 334: apksim's window owns a detached session, and the new instance's starts hidden. Shown again. With the
      // tab gone launch() opened no stream or watcher for it, so the window's close button closes it.
      synchronized (windowLock) {
        if (detached) send(SHOW_WINDOW, r -> {});
      }
    } catch (Exception e) {
      if (ended) return;  // the tab left, or the session was stopped, while the app came back
      logLine("[serve] " + e);
      abnormal = true;
      Process dead;
      synchronized (this) {
        dead = process;
      }
      try {
        // The new instance died before its control port: its own exit says how.
        if (dead != null && dead != old && dead.waitFor(3, TimeUnit.SECONDS)) {
          exited(dead);
          synchronized (this) {
            if (ended || process != dead) return;  // explained, or it was a restart of its own and is running again
          }
        }
      } catch (InterruptedException ie) {
        Thread.currentThread().interrupt();
      }
      stop("error", "the app restarted its process and could not be launched again: " + e.getMessage());
    }
  }

  private void joinLog() {
    Thread reading = logReader;
    if (reading != null) {
      try {
        reading.join(2000);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
    }
  }

  private final Object exitLock = new Object();
  private boolean exitHandled;

  /**
   * `handoff` (docs/beam.md, phase 5): the app quits (so what it wrote is flushed), its data slot and .device folder
   * are packed (SlotPack) into `STATE/serve/handoff/<id>.zip`, and the tab gets `h {"ticket", "size"}`, a ticket for
   * `GET /api/beam/data` the visitor's agent downloads it with; then the session ends without a word (the tab is moving
   * it), its slot erased as always. The pack is kept until the ticket expires. A tab gets `h {"error"}` when it cannot.
   */
  private void handoff() {
    handingOff = true;
    Path slot = dataDir;
    if (slot == null || ended) {
      handingOff = false;
      ws.sendText("h {\"error\":\"the app has no data yet\"}");
      return;
    }
    // The slot comes from the instance's output, which app code (attachBaseContext) can write first: it must be one
    // of this server's slots, and one the session's own JVM (known by the kernel, not by what it prints) holds open,
    // checked while it still runs. Else the app could name any folder (the server user's, or another visitor's slot)
    // for the server to pack and hand to this tab.
    String why = handoffSlotProblem(slot);
    if (why != null) {
      logLine("[serve] no handoff: " + why);
      handingOff = false;
      ws.sendText("h {\"error\":" + Http.q(why) + "}");
      return;
    }
    synchronized (exitLock) {
      if (exitHandled) {
        // The instance has just exited (a crash being explained, or the app restarting its process): nothing to pack.
        handingOff = false;
        ws.sendText("h {\"error\":\"the app is not running\"}");
        return;
      }
      exitHandled = true;  // its quit below is not an exit to report: this ends the session itself
    }
    try {
      synchronized (replies) {
        if (controlOut != null) controlOut.println("quit");
      }
      Process p;
      synchronized (this) {
        p = process;
      }
      if (p != null) p.waitFor(20, TimeUnit.SECONDS);
      long jvm = instancePid;
      if (jvm > 0) {
        ProcessHandle.of(jvm).ifPresent(h -> {
          try {
            h.onExit().get(10, TimeUnit.SECONDS);
          } catch (Exception e) {
            // packed as far as it was written
          }
        });
      }
      Path dir = serve.state.resolve("serve/handoff");
      Files.createDirectories(dir);
      byte[] rnd = new byte[12];
      new java.security.SecureRandom().nextBytes(rnd);
      String hid = "d" + java.util.HexFormat.of().formatHex(rnd);
      Path zip = dir.resolve(hid + ".zip");
      long skipped;
      try {
        skipped = packWithDeadline(slot, zip);
      } catch (IOException | RuntimeException e) {
        Files.deleteIfExists(zip);
        throw e;
      }
      String sha = serve.catalog.sha256(zip);
      logLine("[serve] handed off its data (" + (Files.size(zip) >> 10) + " KB) to the tab's Mac");
      if (skipped > 0) logLine("[serve] left out of the handoff: " + skipped + " links or special files");
      ws.sendText("h {\"ticket\":" + Http.q(serve.tickets.mint(hid, sha)) + ",\"size\":" + Files.size(zip)
          + (skipped > 0 ? ",\"skipped\":" + skipped : "") + "}");
    } catch (IOException | RuntimeException e) {
      logLine("[serve] could not hand off its data: " + e);
      ws.sendText("h {\"error\":" + Http.q(String.valueOf(e.getMessage())) + "}");
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    }
    stop(null);
  }

  /**
   * SlotPack.pack on a thread of its own, watched: a process the app left running can swap a file for a named pipe
   * between the check and the open, and that open blocks (uninterruptibly) until something writes to the pipe, as a
   * read from a pipe that never ends does. With no progress for 15 s the pack is interrupted (which ends a read) and its
   * pending open released (Progress.unstick: an open of the same name for writing). That fails when the app has
   * swapped the name again meanwhile, leaving the open blocked on a pipe nothing can name; so, still stuck 15 s later,
   * the pack is given up and the handoff fails, and the session still ends and frees its place. The thread is then
   * left blocked for good, holding only its folder handles (its zip is closed and deleted here).
   */
  private long packWithDeadline(Path slot, Path zip) throws IOException, InterruptedException {
    SlotPack.Progress progress = new SlotPack.Progress();
    Throwable[] failed = {null};
    java.io.OutputStream out = Files.newOutputStream(zip);
    Thread t = Thread.ofPlatform().daemon().name("serve-pack-" + id).start(() -> {
      try (out) {
        SlotPack.pack(serve.state, slot, slot.getParent().getFileName().toString(), out, progress);
      } catch (Throwable e) {
        failed[0] = e;
      }
    });
    long seenFiles = -1, seenBytes = -1, since = System.currentTimeMillis();
    boolean nudged = false;
    while (true) {
      t.join(1000);
      if (!t.isAlive()) break;
      long now = System.currentTimeMillis();
      if (progress.files != seenFiles || progress.bytes != seenBytes) {
        seenFiles = progress.files;
        seenBytes = progress.bytes;
        since = now;
        nudged = false;
      } else if (now - since > STALL_MS && !nudged) {
        logLine("[serve] packing the app's data has not moved for " + STALL_MS / 1000 + " s: unblocking it");
        t.interrupt();
        Thread.ofPlatform().daemon().name("serve-pack-unstick-" + id).start(progress::unstick);
        nudged = true;
        since = now;
      } else if (now - since > STALL_MS) {
        try {
          out.close();
        } catch (IOException e) {
          // closed either way
        }
        throw new IOException("the app's data could not be read (a file that never ends)");
      }
    }
    if (failed[0] instanceof IOException e) throw e;
    if (failed[0] instanceof RuntimeException e) throw e;
    if (failed[0] != null) throw new IOException(failed[0]);
    return progress.skipped;
  }

  /** How long a pack may go without reading a byte before it is unblocked, then given up (packWithDeadline). */
  static long STALL_MS = Long.getLong("apksim.packStallMs", 15_000);

  /** Why this session's data slot may not be handed off, or null. */
  private String handoffSlotProblem(Path slot) {
    Path dir = slot.toAbsolutePath().normalize();
    Path data = serve.state.resolve("cache/data").toAbsolutePath().normalize();
    if (dir.getParent() == null || !data.equals(dir.getParent().getParent())
        || !dir.getFileName().toString().matches("(" + java.util.regex.Pattern.quote(serve.home) + "|bm[0-9a-f]{12}|ks[0-9a-f]{12})-[0-9]+")) {
      return "the app's data slot is not one of this server's";
    }
    long pid = instancePid;
    if (pid <= 0) return "the app's process is not known";
    if (!holdsOpen(pid, dir.resolve(".lock"))) return "the app's data slot is not its own";
    // Over the limits the agent unpacks within: said now, while the app still runs here, not after it quit. (The
    // pack itself checks again: this count may change before then.)
    long[] used = {1, 0};  // entries (the package one), bytes
    for (Path root : List.of(dir, dir.resolveSibling(dir.getFileName() + ".device"))) {
      if (!Files.isDirectory(root, java.nio.file.LinkOption.NOFOLLOW_LINKS)) continue;
      // Files and folders alike (each is an entry), and no further than the limit: a slot of millions of empty folders
      // must not keep this walking.
      try (Stream<Path> all = Files.walk(root)) {
        var it = all.iterator();
        long listed = 0;
        while (it.hasNext() && used[0] <= SlotPack.MAX_FILES && used[1] <= SlotPack.MAX_BYTES) {
          Path f = it.next();
          if (f.equals(root)) continue;
          if (++listed > SlotPack.MAX_LISTED) return "the app's data has more than " + SlotPack.MAX_LISTED + " entries to look at";
          // As pack and unpack limit them, said now: a pack that fails after the app quit would lose its data.
          Path rel = root.relativize(f);
          boolean isDir = Files.isDirectory(f, java.nio.file.LinkOption.NOFOLLOW_LINKS);
          if (rel.getNameCount() - (isDir ? 0 : 1) > SlotPack.MAX_DEPTH) return "the app's data has folders over " + SlotPack.MAX_DEPTH + " deep";
          if (rel.toString().length() + 8 > SlotPack.MAX_NAME) return "a name in the app's data is over " + SlotPack.MAX_NAME + " characters";
          if (Files.isDirectory(f, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
            used[0]++;
          } else if (Files.isRegularFile(f, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
            used[0]++;
            try {
              used[1] += Files.size(f);
            } catch (IOException e) {
              // gone meanwhile
            }
          }
        }
      } catch (IOException | RuntimeException e) {
        return "the app's data could not be read: " + e.getMessage();
      }
    }
    if (used[0] > SlotPack.MAX_FILES) return "the app's data has more than " + (SlotPack.MAX_FILES - 1) + " files and folders to move";
    if (used[1] > SlotPack.MAX_BYTES) return "the app's data is over " + (SlotPack.MAX_BYTES >> 20) + " MB to move";
    return null;
  }

  /** Whether process `pid` has `file` open: /proc on Linux, lsof elsewhere. */
  static boolean holdsOpen(long pid, Path file) {
    try {
      Path real = file.toRealPath();
      Path fds = Path.of("/proc", Long.toString(pid), "fd");
      if (Files.isDirectory(fds)) {
        try (Stream<Path> all = Files.list(fds)) {
          return all.anyMatch(f -> {
            try {
              return real.equals(Files.readSymbolicLink(f));
            } catch (IOException | RuntimeException e) {
              return false;
            }
          });
        }
      }
      Process l = new ProcessBuilder("lsof", "-t", "--", real.toString()).redirectErrorStream(true).start();
      String out = new String(l.getInputStream().readAllBytes(), StandardCharsets.UTF_8);
      l.waitFor(5, TimeUnit.SECONDS);
      return out.lines().map(String::strip).anyMatch(Long.toString(pid)::equals);
    } catch (IOException | RuntimeException e) {
      return false;
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      return false;
    }
  }

  private void explainExit(Process p) {
    Thread reading = logReader;
    if (reading != null) {
      try {
        reading.join(2000);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
    }
    int status = p.exitValue();
    if (deviceSerial() != null) {
      // The bridge says why it ended (the device unplugged or refused, its server gone); the app on it may run on.
      String dw = deviceExit;
      stop(status == 0 ? "exit" : "other", dw != null ? dw : "the device session ended (status " + status + ")");
      return;
    }
    String why = "the app exited (status " + status + ")";
    if (status != 0) {
      abnormal = true;
      // The JVM's crash report is summarised into the log, then deleted (it holds the environment and a memory map).
      List<String> hs = serve.beam ? beamHsErr() : Crash.takeHsErr(serve.logs, p.pid(), pid, crash.hsErrPid());
      // Its frames go to the log file only: the tab's last lines stay the app's own output and the report's header.
      for (String l : hs) logLine(l, l.startsWith("[hs_err] #") || l.startsWith("[hs_err] unreadable"));
      String reason = Crash.hsErrReason(hs);
      if (reason != null) logLine("[apksim] exit " + status + ": " + reason, false);  // as a launch's own --crash-summary words it
      else if (crash.text() != null) reason = crash.text();
      if (reason != null) why += ": " + reason;
    }
    stop(status != 0 ? "crash" : "exit", why);
  }

  /**
   * Whether this PID is an apksim JVM that launched this APK: its scratch's launch.info, which Main writes before any app
   * code runs, names it. A PID read from an instance's output is the app's to forge.
   */
  static boolean launched(Serve serve, long pid, Path apk) {
    try {
      Path info = serve.state.resolve("tmp").resolve(Long.toString(pid)).resolve("launch.info");
      if (!Files.isRegularFile(info, java.nio.file.LinkOption.NOFOLLOW_LINKS)) return false;
      List<String> lines = Files.readAllLines(info);
      return !lines.isEmpty() && lines.get(0).equals("apk=" + apk.toAbsolutePath())
          && ProcessHandle.of(pid).flatMap(h -> h.info().command()).map(c -> c.contains("java")).orElse(false);
    } catch (IOException | RuntimeException e) {
      return false;
    }
  }

  /**
   * After its client has gone: waits up to 5 s for a (standby) JVM, then kills it, as endInstance does; only one that
   * {@link #launched} this APK.
   */
  static void endJvm(Serve serve, long pid, Path apk) {
    if (pid <= 0 || !launched(serve, pid, apk)) return;
    ProcessHandle.of(pid).ifPresent(h -> {
      try {
        h.onExit().get(5, TimeUnit.SECONDS);
      } catch (Exception e) {
        h.destroyForcibly();
        try {
          h.onExit().get(3, TimeUnit.SECONDS);
        } catch (Exception e2) {
          // nothing more to do
        }
      }
    });
  }

  private static Socket connect(int port) throws IOException {
    Socket s = new Socket(InetAddress.getLoopbackAddress(), port);
    s.setTcpNoDelay(true);
    // A device bridge (issue 626) serves its port only to whoever sends its token first: a page posting to a loopback
    // port, or another local program, must not reach the real device behind it. The bridge answers nothing to it.
    String token = BRIDGE_TOKENS.get(port);
    if (token != null) s.getOutputStream().write(("auth " + token + "\n").getBytes(StandardCharsets.US_ASCII));
    return s;
  }

  /** The device bridges' tokens by their control port (issue 626). */
  private static final Map<Integer, String> BRIDGE_TOKENS = new java.util.concurrent.ConcurrentHashMap<>();
  /** This session's bridge token (a device session), given to the bridge in its environment. */
  private final String bridgeToken = java.util.HexFormat.of().formatHex(secureBytes()) + java.util.HexFormat.of().formatHex(secureBytes());

  private void readLog(Process process, CompletableFuture<Integer> port) {
    boolean onDevice = deviceSerial() != null;
    try (BufferedReader r = new BufferedReader(new InputStreamReader(process.getInputStream(), StandardCharsets.UTF_8))) {
      for (String line; (line = r.readLine()) != null; ) {
        logLine(line);
        if (onDevice) {
          // A device session's output holds the app's logcat lines (the device's to write): only the bridge's own lines,
          // which start the line, are read, and none of the instance's markers (data slot, permissions) apply.
          if (line.startsWith("[device-inspect] {") && line.length() < 20_000) {
            // The inspector's state on the device (issue 707), whenever it changes.
            deviceInspect = line.substring("[device-inspect] ".length());
            // Off this thread (a slow tab must not hold up the log), one at a time, each with the state as it is when
            // its turn comes: the last one sent is the newest.
            Thread.ofVirtual().start(() -> {
              deviceInspectSend.lock();
              try {
                ws.sendText("d {\"inspectDevice\":" + deviceInspect + "}");
              } finally {
                deviceInspectSend.unlock();
              }
            });
            continue;
          }
          if (port.isDone()) {
            if (line.startsWith("[apksim] exit ")) deviceExit = line.replaceFirst("^\\[apksim\\] exit [0-9]+: ", "");
          } else {
            Matcher dm = CONTROL_PORT.matcher(line);
            if (line.startsWith("[apksim] control port ") && dm.find()) {
              int bp = Integer.parseInt(dm.group(1));
              BRIDGE_TOKENS.put(bp, bridgeToken);
              port.complete(bp);
            }
            if (line.startsWith("[apksim] exit ")) deviceExit = line.replaceFirst("^\\[apksim\\] exit [0-9]+: ", "");
            if (line.startsWith("[device] ")) {
              String what = line.substring(9);
              Thread.ofVirtual().start(() -> ws.sendText("p " + what));
            }
          }
          continue;
        }
        crash.line(line);
        // Issue 577: the launcher says why a launch was cold; the agent's own log gets it too.
        if (line.startsWith("[apksim] cold launch: ")) System.err.printf("[serve] session %s: %s%n", id, line.substring("[apksim] ".length()));
        Matcher m = TRANSLATED.matcher(line);
        if (m.find() && firstFrameMillis < 0 && System.currentTimeMillis() - lastProgress > 1000) {
          lastProgress = System.currentTimeMillis();
          String what = "translating classes: " + m.group(1);
          Thread.ofVirtual().start(() -> ws.sendText("p " + what));
        }
        m = CONTROL_PORT.matcher(line);
        if (m.find()) port.complete(Integer.parseInt(m.group(1)));
        // A beamed session's adb device (issue 397): the first such line, and only before the data slot's, so before any
        // app code runs (what the app prints later is never taken for it).
        if (wantsAdb() && adbPort == 0 && !slotSeen && (m = ADB_PORT.matcher(line)).find()) {
          int ap = Integer.parseInt(m.group(1));
          adbPort = ap;
          Thread.ofVirtual().start(() -> ws.sendText("d {\"adb\":" + ap + "}"));
        }
        m = DATA_SLOT.matcher(line);
        if (!serve.artBeam() && m.find() && !slotSeen) {  // ART beam has no slot. Never take a path from app output.
          slotSeen = true;
          // A restarted app is back in the slot it left (its launch was told which): the session's slot stays the first.
          if (dataDir == null) dataDir = Path.of(m.group(1));
          pid = Long.parseLong(m.group(2));
        }
        // An app restarting its own process (dev.apksim.Restarts): the instance exits, and exited() starts the next.
        if (!serve.artBeam() && line.startsWith("[apksim] restart: ") && line.endsWith(RESTART_MARK)) {
          restartAsked = true;
          restartAskedNanos = System.nanoTime();
        }
        m = PERMISSION.matcher(line);
        if (m.find()) {
          String perms = m.group(1);
          // Not on this thread: a tab that stopped reading must not stop the log (and the data slot) being read.
          Thread.ofVirtual().start(() -> ws.sendText("q " + perms));
        }
      }
    } catch (IOException e) {
      // the process ended
    }
    port.completeExceptionally(new IOException("the instance ended before it opened its control port (see the log)"));
  }

  /**
   * Issue 418: who may read this session's log once it is gone, `ID.access` beside the log (the agent answers
   * `/beam/sessions/ID/log` from it): the key this tab was sent and the site that started it. The agent only.
   */
  private void writeLogAccess() {
    if (!serve.beam || fileKey == null) return;
    java.util.Properties pr = new java.util.Properties();
    pr.setProperty("key", fileKey);
    pr.setProperty("site", site == null ? "" : site);
    try (java.io.OutputStream o = Files.newOutputStream(serve.logs.resolve(id + ".access"))) {
      pr.store(o, null);
    } catch (IOException e) {
      // the log is then readable while the session runs only
    }
  }

  private void logLine(String line) {
    logLine(line, true);
  }

  /** `forTab`: whether the line is also one of the last lines a tab gets when the session ends badly. */
  private synchronized void logLine(String line, boolean forTab) {
    if (log == null) return;
    try {
      log.write(line);
      log.write('\n');
      log.flush();
      if (!forTab) return;
      tail.add(Crash.clip(line));
      if (tail.size() > Crash.TAB_LINES) tail.poll();
    } catch (IOException e) {
      // nothing to do
    }
  }

  // ---------------------------------------------------------------- rejoin after a reload (issue 529)

  /** An armed hold lapses this long after it was armed, unused. */
  static final long HOLD_ARMED_MS = 60_000;
  /** Wrong tokens a held session takes before it ends its hold: a token is 128 bits, so this only stops a loop. */
  static final int HOLD_TRIES = 5;

  /** The armed hold's one-time token (hex), or null. Guarded by this. */
  private String holdToken;
  private long holdArmedAt;
  /** The tab's socket closed with a hold armed: the session waits for a rejoin until {@link #heldUntil}. Guarded by this. */
  private boolean held;
  private long heldUntil;
  private int holdTries;
  /** The socket a rejoin handed over, for the tab thread to read next. Guarded by this. */
  private WebSocket rejoined;
  /** The last JPEG frame from the instance, for a tab that rejoins while the screen is still. */
  private volatile byte[] lastJpeg;
  /** A handoff to the visitor's Mac began: the session is ending by its own move, so no hold. */
  private volatile boolean handingOff;
  /** The tab's last `touch down|move` with no `up` or `cancel` after it, lifted when its socket closes held. */
  private volatile String lastTouch;

  /**
   * `hold` (arm) or `hold off`: the tab is about to reload and wants its session to outlive this socket. Answered
   * `d {"hold":TOKEN,"graceS":N}`, or `d {"hold":null,"reason":...}` when there is none to have.
   */
  private void holdCommand(boolean on) {
    String answer;
    synchronized (this) {
      String refusal = !on ? null
          : serve.rejoinGraceSeconds <= 0 ? "this server does not hold sessions for a rejoin (--rejoin-grace 0)"
          : ended ? "the session is ending"
          : detached ? "apksim's window owns this session"
          : handingOff ? "the session is moving to this Mac"
          : null;
      if (!on || refusal != null) {
        holdToken = null;
        answer = "d {\"hold\":null" + (refusal == null ? "" : ",\"reason\":" + Http.q(refusal)) + "}";
      } else {
        holdToken = HexFormat.of().formatHex(secureBytes());
        holdArmedAt = System.currentTimeMillis();
        holdTries = 0;
        answer = "d {\"hold\":" + Http.q(holdToken) + ",\"graceS\":" + serve.rejoinGraceSeconds + "}";
      }
    }
    ws.sendText(answer);
  }

  /**
   * The tab thread's socket `closed` has gone. With a hold armed (and still valid) the session is held for the grace
   * period: returns the socket that rejoined, or null when none did (the session then ends as on any close).
   */
  private WebSocket awaitRejoin(WebSocket closed) {
    String touch;
    synchronized (this) {
      long now = System.currentTimeMillis();
      if (ended || detached || handingOff || ws != closed || holdToken == null || now - holdArmedAt > HOLD_ARMED_MS
          || serve.rejoinGraceSeconds <= 0) {
        holdToken = null;
        return null;
      }
      held = true;
      heldUntil = now + serve.rejoinGraceSeconds * 1000L;
      lastInput = now;  // the idle limit counts from here: the gap is no one's input
      touch = lastTouch;
      lastTouch = null;
    }
    logLine("[serve] the tab left with a hold: waiting " + serve.rejoinGraceSeconds + " s for it to rejoin");
    System.err.printf("[serve] session %s held for %d s%n", id, serve.rejoinGraceSeconds);
    liftTouch(touch);
    if (viewers != null) viewers.text("p reconnecting");
    synchronized (this) {
      try {
        while (!ended && rejoined == null && held) {
          long left = heldUntil - System.currentTimeMillis();
          if (left <= 0) break;
          wait(left);
        }
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
      WebSocket next = rejoined;
      rejoined = null;
      if (next == null || ended) {
        held = false;
        holdToken = null;
        notifyAll();
        logLine("[serve] no rejoin within " + serve.rejoinGraceSeconds + " s");
        return null;
      }
      return next;
    }
  }

  /**
   * A new socket presents the hold's token (`/ws?rejoin=ID&hold=TOKEN`): it becomes the controlling tab, its upgrade
   * answer and `info` (the `i` message) written first. Answers null when it did, else why not (nothing written). The
   * caller then greets it ({@link #greetRejoined}), and frames flow after that.
   */
  String rejoin(WebSocket nw, String token, boolean still, Upgrade upgrade, java.util.function.Supplier<String> info)
      throws IOException {
    WebSocket old;
    synchronized (this) {
      // The reloaded page may come before its old socket's close has been read (a proxy, a busy server): an armed hold
      // is waited for, briefly, rather than answered "no hold" (the page would start a second session).
      long until = System.currentTimeMillis() + 2000;
      try {
        while (!ended && !held && holdToken != null && System.currentTimeMillis() < until) wait(100);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
      if (ended) return "the session has ended";
      if (!held || holdToken == null) return "no hold to rejoin (it lapsed, or the tab did not ask for one)";
      if (token == null || !java.security.MessageDigest.isEqual(token.getBytes(StandardCharsets.US_ASCII),
          holdToken.getBytes(StandardCharsets.US_ASCII))) {
        if (++holdTries >= HOLD_TRIES) {
          holdToken = null;
          held = false;  // the waiting tab thread ends the session
          notifyAll();
        }
        return "not this session's hold";
      }
      // Still frames only for a page that says it shows them (an older page's decoder would take one for video), set
      // before the socket is the session's: from then on frames flow (under this lock, as readFrames reads it).
      stillTab(still);
      // The upgrade and the `i` message before the socket is the session's: from then on anything may write to it.
      upgrade.write();  // a failure leaves the token, for the page's next try
      holdToken = null;
      nw.sendText(info.get());
      old = takeTab(nw);
    }
    old.abort();  // closed by the browser already: its descriptor goes now, not when the session ends
    logLine("[serve] the tab rejoined");
    System.err.printf("[serve] session %s rejoined%n", id);
    return null;
  }

  /** `nw` becomes the controlling tab's socket, with nothing left of the last tab's window, link or pace. Returns the old one. */
  private WebSocket takeTab(WebSocket nw) {
    synchronized (this) {
      WebSocket old = ws;
      ws = nw;
      nw.onPong = this::ponged;
      // A new tab: a new frame window, and nothing it cannot decode (an H.264 delta needs its keyframe).
      waiting.clear();
      asideStill = null;
      flying.clear();
      inFlight = 0;
      inFlightBytes = 0;
      dropToKey = true;
      // And a new link: the old tab's round trips and frame interval would size the window for it (a tab moving from a
      // 20 ms link to a 150 ms one kept the 20 ms ping for seconds of motion). Until the first pong the window is 2.
      pingCount = 0;
      ackCount = 0;
      pingsSince = System.nanoTime();
      lastProbe = 0;
      frameIntervalMs = FIRST_FRAME_INTERVAL_MS;
      lastFrameNanos = 0;
      if (pacer.paceMs > 0) sendStream("pace 0\n");
      pacer = new Pacer();
      if (bitrate != null) {
        if (bitrate.kbps() != serve.bitrateKbps) sendStream("bitrate " + serve.bitrateKbps + "\n");
        bitrate = new BitrateAdaptor(serve.bitrateKbps);
      }
      lastInput = System.currentTimeMillis();
      return old;
    }
  }

  /**
   * After {@link #rejoin} (or {@link #attach}) and the server's `i` message: the session's state as it is now, then frames from a keyframe,
   * and the tab thread reads the new socket.
   */
  void greetRejoined(WebSocket nw) {
    nw.sendText("d {\"skin\":" + (skin == null ? "null" : Http.q(skin)) + ",\"device\":" + Http.q(device) + "}");
    if (fileKey != null) nw.sendText("f " + fileKey);
    if (serve.beam) nw.sendText("k " + (keep || detached ? "on" : "off"));
    if (keptState != null) nw.sendText("d {\"kept\":" + Http.q(keptState) + "}");
    if (viewers != null) nw.sendText("d {\"viewers\":" + viewers.count() + "}");
    if (adbPort > 0) nw.sendText("d {\"adb\":" + adbPort + "}");
    if (streamReady) nw.sendText("c " + codecName());  // the session's, whatever the new socket asked
    if (firstFrameMillis >= 0) nw.sendText("p first frame after " + firstFrameMillis + " ms");
    synchronized (this) {
      held = false;
      rejoined = nw;
      notifyAll();
    }
    if (viewers != null) viewers.text("p reconnected");
    if (isVideo()) {
      askKey();  // sent even when the screen is still
    } else {
      // A still JPEG screen sends nothing new: the last picture goes again (each JPEG frame is whole).
      byte[] last = lastJpeg;
      synchronized (this) {
        if (last != null && waiting.isEmpty()) waiting.add(last);
        notifyAll();
      }
    }
  }

  /** Writes a rejoining socket's upgrade answer (Serve). */
  interface Upgrade {
    void write() throws IOException;
  }

  /** The session has ended and its tab has been told why ({@link #stop}). Guarded by this. */
  private boolean told;

  /**
   * Until the session has ended and said so, or the rejoined socket `nw` closes or is replaced: its connection's thread
   * waits here, and the socket is closed when it returns. Not only until `ended`: the reason (`e`, `x`) is sent after that.
   */
  void awaitSocketDone(WebSocket nw) {
    synchronized (this) {
      try {
        while (!told && ws == nw && !nw.closed()) wait(1000);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
    }
  }

  /** Whether the session is waiting for its tab to rejoin (`/api/status`). */
  synchronized boolean held() {
    return held;
  }

  // ---------------------------------------------------------------- frames

  private void readFrames(Process instance, Socket stream) {
    try {
      DataInputStream in = new DataInputStream(new java.io.BufferedInputStream(stream.getInputStream(), 1 << 16));
      // "ok stream", or "ok stream vp9|h264|jpeg" when a codec was asked for: the tab is told which before any frame.
      StringBuilder line = new StringBuilder();
      for (int c; (c = in.read()) != '\n'; ) {
        if (c < 0) throw new IOException("the stream ended before its answer");
        line.append((char) c);
      }
      String reply = line.toString().trim();
      String codec = reply.equals("ok stream vp9") ? "vp9" : reply.equals("ok stream h264") ? "h264" : null;
      if (line.toString().startsWith("error: ")) {
        // A device session's stream is H.264 only (issue 626): say why rather than a stream that "ended".
        stop("error", line.substring(7));
        return;
      }
      if (stream != this.stream) return;  // closed with its tab before it began
      // Only now may the tab's lines reach the stream: before its answer, Control still reads the connection as a
      // command line, and a `viewport` there would be taken for a command (or swallowed by its reader's buffer).
      videoCodec = codec;
      streamReady = true;
      sendViewport();
      if (viewers != null) viewers.codec(codecName());
      if (options.containsKey("codec")) ws.sendText("c " + codecName());
      while (!ended && stream == this.stream) {
        int len = in.readInt();
        if (len < 20 || len > 64 << 20) throw new IOException("a frame of " + len + " bytes");
        byte[] frame = new byte[len];
        in.readFully(frame);
        // The viewers first, and whatever the tab's own state: one that has fallen behind drops frames they still get.
        if (viewers != null) viewers.frame(frame);
        if (firstFrameMillis < 0) {
          firstFrameMillis = System.currentTimeMillis() - launchedAt;
          ws.sendText("p first frame after " + firstFrameMillis + " ms");
          // Serve's instances start no standby themselves (APKSIM_STANDBY_REFILL=0; a beamed one's would inherit its
          // sandbox): serve does, unless its sessions are at --max (Serve.warmStandby).
          if (serve.standbys()) Thread.ofVirtual().name("serve-standby").start(() -> {
            try {
              Thread.sleep(1000);  // as an instance does: not while the app is starting
            } catch (InterruptedException e) {
              return;
            }
            serve.warmStandby();
          });
          System.err.printf("[serve] session %s: %s first frame after %d ms%n", id, app.name(), firstFrameMillis);
        }
        boolean video = isVideo();
        if (!video) lastJpeg = frame;
        if (video && isStill(frame)) {
          // A still frame: outside the H.264 chain and the pacing. It goes only to a tab that asked, never queued behind
          // video: with frames still waiting for a tab that is behind, it is put aside until they have gone (acked), so
          // a settled screen still ends sharp; a newer frame that comes first replaces it (below), and it is never a
          // reason for a keyframe.
          synchronized (this) {
            if (held || !tabStill) {
              stillsDropped++;
            } else if (!dropToKey && waiting.isEmpty()) {
              waiting.add(frame);
              notifyAll();
            } else {
              if (asideStill != null) stillsDropped++;
              asideStill = frame;
            }
          }
          continue;
        }
        boolean askKey = false;
        int paceAsk = -1;
        int bitrateAsk = -1;
        synchronized (this) {
          if (held) continue;  // no tab until a rejoin, which starts from a keyframe (or the last JPEG): nothing waits
          // A still frame not sent yet shows older pixels than this one: it goes.
          if (video && waiting.removeIf(Session::isStill)) stillsDropped++;
          if (asideStill != null) {
            asideStill = null;
            stillsDropped++;
          }
          long n = System.nanoTime();
          // Gaps over 250 ms are a still screen (unchanged images are not sent), not the app's frame rate.
          double gap = (n - lastFrameNanos) / 1e6;
          // 0.3 a frame, the same both ways: quick enough that the window has grown a few frames into a drag. Following
          // a shorter gap faster than a longer one biased it low (120 Hz frames 5 and 12 ms apart settled at ~6 ms), so
          // the window grew past what the link needs and a slow decoder queued more frames (p95 172 -> 458 ms).
          if (lastFrameNanos != 0 && gap <= 250) frameIntervalMs += (gap - frameIntervalMs) * 0.3;
          lastFrameNanos = n;
          if (video) paceAsk = pacer.frame(n);
          if (!video) {
            waiting.clear();
            waiting.add(frame);
          } else if (len > 20 && frame[20] == 1) {
            waiting.clear();
            waiting.add(frame);
            dropToKey = false;
          } else if (!dropToKey && waiting.size() >= MAX_WAITING) {
            // The tab is behind: what waits goes, and so does every frame until a keyframe.
            waiting.clear();
            dropToKey = askKey = true;
            long[] oldest = flying.peek();
            long oldestSent = oldest == null ? Pacer.NONE : oldest[0];
            boolean stalled = pacer.isStalled(n, oldestSent);
            int p = pacer.dropped(n, tabFrameMs(), oldestSent);
            if (p >= 0) paceAsk = p;
            if (bitrate != null) bitrateAsk = bitrate.dropped(n, stalled);
          } else if (!dropToKey) {
            waiting.add(frame);
          }
          notifyAll();
          // Under the lock, as acked() sends its own: pace and bitrate updates reach the instance in order.
          if (paceAsk >= 0) sendStream("pace " + paceAsk + "\n");
          if (bitrateAsk > 0) sendStream("bitrate " + bitrateAsk + "\n");
        }
        if (askKey) askKey();
      }
    } catch (IOException e) {
      // the instance went away, or ended the stream (H.264 that kept failing)
    }
    streamEnded(instance, stream);
  }

  /**
   * The frame stream ended while the session runs: the tab would wait on its last frame (or "Starting...") for good,
   * so the session stops and says so. An instance that exited says why itself (onExit), so it is given a moment.
   */
  private void streamEnded(Process p, Socket mine) {
    // A detached session's stream goes with its tab: closeTab has let go of it, and a later tab may have its own.
    if (ended || tabGone || mine != stream) return;
    try {
      if (p != null && p.waitFor(2, TimeUnit.SECONDS)) return;  // onExit's stop has the reason
    } catch (InterruptedException e) {
      return;  // the session is being torn down
    }
    if (ended || tabGone || mine != stream) return;
    if (detached) dropTab("the screen stream ended");  // the window has the session: only the tab is let go
    else stop("the screen stream ended (see the server log)");
  }

  /** An H.264 stream's still frame (flag 2 at offset 20: FrameStream.Stills). */
  private static boolean isStill(byte[] f) {
    return f.length > 20 && f[20] == 2;
  }

  private void sendFrames() {
    try {
      while (!ended) {
        byte[] f;
        WebSocket to;
        synchronized (this) {
          // Held (issue 529): no tab to send to until one rejoins, which clears what waits and asks for a keyframe.
          while (held || waiting.isEmpty() || !mayFly(waiting.peek().length)) wait();
          f = waiting.poll();
          inFlight++;
          inFlightBytes += f.length;
          // The third value marks a still frame: its ack keeps the window's count but says nothing of the tab's
          // decoding speed (the pacer) or its round trip (an image decode, not a video frame's).
          flying.add(new long[] {System.nanoTime(), f.length, isVideo() && isStill(f) ? 1 : 0});
          to = ws;
        }
        long now = System.nanoTime();
        if (now - lastProbe > 500_000_000L) {
          lastProbe = now;
          to.ping(java.nio.ByteBuffer.allocate(8).putLong(now).array());
        }
        try {
          to.sendBinary(new byte[0], f, 0, f.length);
        } catch (IOException e) {
          // The tab's socket closed: the session ends, or another tab takes it (a hold's rejoin, a detached session's
          // attach), which resets the frame window. The sender waits for either.
          synchronized (this) {
            while (!ended && ws == to) wait(1000);
          }
          continue;
        }
        if (isVideo() && isStill(f)) stillsSent++;
        else framesSent++;
        bytesSent += f.length;
      }
    } catch (InterruptedException e) {
      // the session ended
    }
  }

  private synchronized void acked() {
    int paceAsk = -1;
    int bitrateAsk = -1;
    long[] f = flying.poll();
    // A still frame put aside while the tab was behind goes once nothing waits before it.
    if (asideStill != null && waiting.isEmpty() && !dropToKey && !held) {
      waiting.add(asideStill);
      asideStill = null;
    }
    if (f != null && f[2] == 1) {
      inFlight--;
      inFlightBytes -= f[1];
    } else if (f != null) {
      inFlight--;
      inFlightBytes -= f[1];
      long t = System.nanoTime();
      double ackMs = (t - f[0]) / 1e6;
      if (isVideo()) {
        double ping = pingRttMs();
        paceAsk = pacer.acked(t, f[0], ping, serve.inFlightMax);
        if (bitrate != null) {
          bitrateAsk = bitrate.acked(t, f[0], ping, inFlightBytes, IN_FLIGHT_BYTES, pacer.paceMs);
        }
      }
      ackRtts[ackCount++ % ackRtts.length] = ackMs;
    }
    notifyAll();
    // Under the lock, as the reader thread sends its own: pace and bitrate updates reach the instance in order.
    if (paceAsk >= 0) sendStream("pace " + paceAsk + "\n");
    if (bitrateAsk > 0) sendStream("bitrate " + bitrateAsk + "\n");
  }

  private synchronized int streamBitrateKbps() {
    return bitrate != null ? bitrate.kbps() : serve.bitrateKbps;
  }

  private synchronized long stillsDropped() {
    return stillsDropped;
  }

  private synchronized int pacerKeyDrops() {
    return pacer.keyDrops;
  }

  private synchronized double pacerBusyMs() {
    return pacer.busyMs();
  }

  private synchronized int pacerPaceMs() {
    return pacer.paceMs;
  }

  /** What a frame costs the path to the tab (its busy time or the link's), in ms, or -1 before it is known. */
  private synchronized double tabFrameMs() {
    return Pacer.tabFrameMs(pacer.busyMs(), window(), ackRttMs());
  }

  /** The quickest of the recent ping round trips in ms, or -1 before the first. */
  private synchronized double pingRttMs() {
    int n = Math.min(pingCount, pingRtts.length);
    if (n == 0) return -1;
    double m = Double.MAX_VALUE;
    for (int i = 0; i < n; i++) m = Math.min(m, pingRtts[i]);
    return m;
  }

  private void ponged(long sentNanos) {
    double ms = (System.nanoTime() - sentNanos) / 1e6;
    if (ms < 0 || ms > 60_000) return;  // the payload is the tab's to echo: not one of our pings
    synchronized (this) {
      if (sentNanos - pingsSince < 0) return;  // a ping sent to the tab before a rejoin
      pingRtts[pingCount++ % pingRtts.length] = ms;
      notifyAll();
    }
  }

  /** The quickest of the recent ack round trips in ms (queueing and a slow tab only add), or -1 before the first. */
  private synchronized double ackRttMs() {
    int n = Math.min(ackCount, ackRtts.length);
    if (n == 0) return -1;
    double m = Double.MAX_VALUE;
    for (int i = 0; i < n; i++) m = Math.min(m, ackRtts[i]);
    return m;
  }

  /**
   * Frames in flight so the link stays full: clamp(ceil(rtt / frame interval) + 1, 2, cap), where cap is `--in-flight`
   * (default 24; below 2 the window is that). Before the first ping round trip, 2.
   */
  private synchronized int window() {
    int cap = serve.inFlightMax, lo = Math.min(MIN_IN_FLIGHT, cap);
    // The ping's round trip, not the acks': an ack waits behind the tab's decoding of the frames before it, so a tab
    // limited by its decoder would grow its own window (and latency) without gaining frames.
    double rtt = pingRttMs();
    if (rtt < 0) return lo;
    return (int) Math.max(lo, Math.min(cap, Math.ceil(rtt / Math.max(frameIntervalMs, 4)) + 1));
  }

  private boolean mayFly(int len) {
    int w = window();
    return inFlight < Math.min(w, MIN_IN_FLIGHT) || (inFlight < w && inFlightBytes + len <= IN_FLIGHT_BYTES);
  }

  /** H.264: a keyframe next, from the instance (one is sent even if the screen is still). */
  private void askKey() {
    sendStream("key\n");
  }

  /** The tab's last `viewport W H`, sent to the instance's stream (and again once it has answered `ok stream`). */
  private volatile String viewport;
  private volatile boolean streamReady;

  private void sendStream(String line) {
    if (isVideo()) sendStreamLine(line);
  }

  /**
   * The tab's latest `viewport` to the stream. It is read under the socket's lock, so of two senders racing (the tab's
   * thread with a new one, the reader as the stream becomes ready) the one writing last writes the newest.
   */
  private void sendViewport() {
    Socket s = stream;
    if (s == null || !streamReady) return;
    try {
      synchronized (s) {
        String v = viewport;
        if (v != null) s.getOutputStream().write((v + "\n").getBytes(StandardCharsets.US_ASCII));
      }
    } catch (IOException e) {
      // the instance went away
    }
  }

  private void sendStreamLine(String line) {
    Socket s = stream;
    if (s == null || !streamReady) return;
    try {
      synchronized (s) {
        s.getOutputStream().write(line.getBytes(StandardCharsets.US_ASCII));
      }
    } catch (IOException e) {
      // the instance went away
    }
  }

  // ---------------------------------------------------------------- input

  // Only the controlling tab reaches onMessage. Viewers never share the control socket.
  // Set on the tab thread before submitting the claim, so a disconnect before the reply also releases it.
  private boolean tabClaim;

  private void inputOwner(String action) {
    WebSocket tab = ws;
    boolean change = !action.equals("status");
    if (change) {
      lastInput = System.currentTimeMillis();
      lastTouch = null;
      tabClaim = action.equals("take");
      send(tabClaim ? "claim human" : "claim release", r -> {
        if (!r.equals("ok")) tab.sendText("r input: handoff refused");
      });
    }
    // Ordered on the same command connection after the runtime's acknowledgement. No lease ID
    // ever crosses the WebSocket. Older runtimes do not know claim source, so hide the controls.
    send("claim source", owner -> {
      if (owner.matches("free|busy|mac|owned")) {
        tab.sendText("d {\"inputOwner\":" + Http.q(owner) + ",\"handoff\":" + change + "}");
      }
    });
  }

  private void onMessage(String text) {
    if (deviceSerial() != null) {
      // Issue 626: words only a simulated device has meaning for.
      String w = text.strip();
      int sp = w.indexOf(' ');
      String word = sp < 0 ? w : w.substring(0, sp);
      if (SIMULATOR_ONLY.contains(word) && !(word.equals("inspect") && inspecting())) {
        ws.sendText("r refused: not on a device session");
        return;
      }
      if (inspecting() && w.matches("inspect tls (retry|install|status)")) {
        // Issue 707: the device's CA and TLS state (DeviceBridge.inspectTls), answered as `n r tls {json}`.
        lastInput = System.currentTimeMillis();
        send("inspecttls " + w.substring("inspect tls ".length()), r -> ws.sendText("n r tls " + r));
        return;
      }
    }
    if (text.equals("hold") || text.equals("hold off")) {
      holdCommand(text.equals("hold"));
      return;
    }
    if (text.equals("ack")) {
      acked();
      return;
    }
    if (text.matches("viewport [0-9]{1,5} [0-9]{1,5}")) {
      // The size the tab shows the stream at (issue 499): the instance encodes no larger. Kept for a stream not open yet.
      viewport = text;
      sendViewport();
      return;
    }
    if (text.equals("key")) {
      // The tab's decoder lost its place (an error, or it started mid-stream): it waits for a keyframe.
      askKey();
      return;
    }
    if (text.startsWith("t ") && text.length() < 40) {
      // Clock: the tab's time back with this machine's (the instance's clock), so it can compare frame times with
      // its own across machines (NTP's way: the sample with the shortest round trip wins).
      java.time.Instant now = java.time.Instant.now();
      ws.sendText(text + " " + (now.getEpochSecond() * 1000 + now.getNano() / 1_000_000.0));
      return;
    }
    if (replaying) {
      if (text.startsWith("rec save")) ws.sendText("r rec: error: wait for replay to finish");
      return;
    }
    if (text.startsWith("y ")) {
      relayAnswer(text);
      return;
    }
    if (text.startsWith("input ") && text.matches("input (status|take|release)")) {
      if (deviceSerial() == null) inputOwner(text.substring(6));
      return;
    }
    if (text.equals("stats")) {
      send("stats", this::onStats);
      return;
    }
    if (text.equals("handoff") && serve.allowBeam && !serve.beam) {
      // Phase 5: the tab moves this session to its Mac with the app's data. Only this session's own socket asks.
      Thread.ofVirtual().name("serve-handoff-" + id).start(this::handoff);
      return;
    }
    if (serve.beam && text.equals("detach")) {
      if (serve.artBeam()) ws.sendText("d {\"error\":\"ART beam sessions are headless\"}");
      else detach();
      return;
    }
    if (serve.beam && text.equals("attach")) {
      // From a tab that attached, once it shows the app; or from the one that detached the session and is still here.
      if (detached) attached();
      else ws.sendText("d {\"detached\":null}");
      return;
    }
    if (serve.beam && detached && text.equals("keep off")) {
      ws.sendText("k on");  // a detached session is kept when it ends
      return;
    }
    if (serve.beam && (text.equals("keep on") || text.equals("keep off"))) {
      if (serve.artBeam()) {
        ws.sendText("k off");
        return;
      }
      // The agent's own, never passed to the instance; only this session's tab reaches this.
      if (savedId != null) {
        // A reopened saved session stays saved: only its owner erases it (apksim beam forget), never a page.
        logLine("[beam] saved session " + savedId + " stays saved (apksim beam forget " + savedId + " erases it)");
        ws.sendText("k on");
        return;
      }
      keep = text.equals("keep on");
      logLine("[beam] keep on this Mac: " + (keep ? "on" : "off"));
      ws.sendText("k " + (keep ? "on" : "off"));
      return;
    }
    if (text.equals("audio stream off") || text.equals("audio stream on") || text.equals("audio codec opus")
        || text.equals("audio codec pcm")) {
      audioStreamCommand(text);
      return;
    }
    if (text.startsWith("inspect watch ") && inspecting()) {
      watchCommand(text);
      return;
    }
    if (text.startsWith("inspect ")) {
      inspectCommand(text, ws::sendText);
      return;
    }
    if (text.startsWith("shell ")) {
      shellCommand(text);
      return;
    }
    if (text.startsWith("rec ")) {
      // Issue 187: the recorder from a tab, where the server allows it (--allow-rec; always on a visitor's own Mac).
      recCommand(text.strip());
      return;
    }
    if (text.strip().matches("logcat (on|off)") && !logcatAllowed()) {
      ws.sendText("r refused: logcat (this server does not allow the app's log in the session's log: --allow-logcat)");
      return;
    }
    String cmd = check(text);
    if (cmd == null && text.strip().matches("logcat (on|off)")) cmd = text.strip();
    if (cmd == null && serve.beam) {
      cmd = checkBeam(text);
      if (serve.artBeam() && cmd != null && cmd.startsWith("window ")) cmd = null;
    }
    if (cmd == null && text.strip().startsWith("device ")) {
      // A size serve names (--device-size) or the app's own default: the name is checked, never passed on as given.
      String name = text.strip().substring(7);
      if (deviceAllowed(serve, app, name)) cmd = "device " + name;
    }
    if (cmd == null && text.strip().startsWith("autofill")) {
      // Not echoed as other refusals are: its first 40 characters would be the sign-in's values.
      ws.sendText("r refused: autofill (autofill [off|fill FIELDS], FIELDS URL-encoded: Label=value&...&submit=Button)");
      return;
    }
    if (cmd == null) {
      ws.sendText("r refused: " + (text.length() > 40 ? text.substring(0, 40) + "..." : text));
      return;
    }
    if (cmd.equals("animscale toggle")) {
      // As DeviceControls does: slow (10) unless already slower than normal; sent as a number so the recorded choice matches.
      float cur = 1f;
      try { cur = Float.parseFloat(options.getOrDefault("animscale", "1")); } catch (NumberFormatException e) { /* normal */ }
      cmd = cur > 1f ? "animscale 1" : "animscale 10";
    }
    // The tab's pace and its visibility, and a read of the failure count, are not someone using it.
    if (!cmd.startsWith("vsync ") && !cmd.startsWith("maxfps ") && !cmd.equals("network failures")) lastInput = System.currentTimeMillis();
    if (cmd.startsWith("touch ")) lastTouch = cmd.startsWith("touch down ") || cmd.startsWith("touch move ") ? cmd : null;
    trackSetting(cmd);
    if (viewers != null && cmd.startsWith("maxfps ")) {
      synchronized (viewers) {
        tabMaxFps = cmd;
        if (lowFps(cmd) && viewers.count() > 0) return;  // applied when the last viewer leaves (viewersChanged)
      }
    }
    if (serve.beam && cmd.startsWith("maxfps ")) {
      beamTabFps = cmd;
      if (detached) return;  // the window's pace meanwhile (windowFps; and see below, after it is sent)
    }
    String wire = cmd;
    if (cmd.startsWith("device ")) {
      device = cmd.substring(7);
      if (viewers != null) viewers.info("\"app\":" + Http.q(app.name()) + ",\"device\":" + Http.q(device));  // for viewers who join later
      launchKind = null;  // the instance's device command gives the new device its own kind
      wire = "device " + deviceSpec(device);
    }
    String shown = cmd;
    boolean quiet = cmd.startsWith("touch ") || cmd.startsWith("wheel ") || cmd.startsWith("type ") || cmd.startsWith("key ")
        || cmd.startsWith("vsync ") || cmd.startsWith("maxfps ") || cmd.matches("device \\d+x\\d+@.*");  // a Fill tab's sizes, many while it resizes
    send(wire, quiet ? null : r -> ws.sendText("r " + shown.split(" ")[0] + ": " + r));
    // The window may have taken the session between the look at `detached` above and this: its pace is the last word.
    if (serve.beam && detached && cmd.startsWith("maxfps ")) windowFps(true);
  }


  // ---------------------------------------------------------------- files and recordings (issue 187)

  /** `apksim beam`: the secret the tab's file requests carry (sent to it on its socket once the instance is up). */
  final String fileKey;
  private long pushedBytes;
  /** Recording ids this session asked for (a file exists once the instance has moved it into place, complete). */
  private final java.util.Set<String> recordings = java.util.concurrent.ConcurrentHashMap.newKeySet();
  /** The id the instance saves its crash bundle under (`--rec-crash-id`); in {@link #recordings} once the file is there. */
  private final String crashRid = newRid();
  /** Set once the instance has ended with its crash bundle written: the tab's `e` message names it. */
  private volatile String crashRec;

  private static String newRid() {
    return Long.toHexString(new java.security.SecureRandom().nextLong() & 0xffffffffffffL | 0x100000000000L).substring(0, 12);
  }

  private static byte[] secureBytes() {
    byte[] b = new byte[16];
    new java.security.SecureRandom().nextBytes(b);
    return b;
  }

  /** A device path a tab may name: a plain one (no white space or control characters, so it is one word on the control line). */
  static boolean plainDevicePath(String p) {
    return p != null && p.length() <= 300 && p.matches("[A-Za-z0-9._@+=,/-]+");
  }

  /** Waits for the instance's answer to one command (the control connection answers in order). */
  private String ask(String cmd, long timeoutMs) throws IOException {
    CompletableFuture<String> f = new CompletableFuture<>();
    send(cmd, f::complete);
    try {
      return f.get(timeoutMs, TimeUnit.MILLISECONDS);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new IOException("interrupted");
    } catch (java.util.concurrent.ExecutionException | java.util.concurrent.TimeoutException e) {
      throw new IOException("the app did not answer");
    }
  }

  /**
   * A tab's upload (`POST .../files?path=`): the bytes are read here, within the limits, and handed to the instance as
   * `devpush`, which writes them where `adb push` could (TabFiles). Returns the JSON answer; throws why not (message
   * shown to the tab, status in {@link PushRefused}).
   */
  String pushFile(String path, java.io.InputStream body, long length) throws IOException {
    if (!plainDevicePath(path)) throw new PushRefused(400, "path: letters, digits and . _ @ + = , / - only");
    for (String seg : path.split("/")) if (seg.equals("..")) throw new PushRefused(400, "path: no .. segments");
    if (!path.startsWith("/") && !path.matches("(files|cache|shared_prefs|databases)/.+")) {
      throw new PushRefused(400, "path: relative paths start with files/, cache/, shared_prefs/ or databases/");
    }
    long max = serve.maxPushMb << 20;
    if (length > max) throw new PushRefused(413, "too large: " + (length >> 20) + " MB (limit " + serve.maxPushMb + " MB a file)");
    if (replaying || ended || controlOut == null) throw new PushRefused(409, "the app is not running yet");
    synchronized (this) {
      if (pushedBytes + Math.max(length, 0) > serve.maxPushTotalMb << 20) {
        throw new PushRefused(413, "this session has taken its " + serve.maxPushTotalMb + " MB of files");
      }
    }
    // The body, its copy and its Base64 text are alive together: ~3 times its size, taken from one budget for every
    // session (the launcher's heap is small) before it is allocated or read, and given back when this upload is done.
    // A known length is reserved at once; a chunked body as it arrives.
    java.util.concurrent.atomic.AtomicLong held = new java.util.concurrent.atomic.AtomicLong();
    if (length >= 0 && !reserve(held, 3 * length)) throw new PushRefused(503, "busy: other uploads are using the server's memory, try again");
    try {
      return pushReserved(path, body, length, max, held);
    } finally {
      INFLIGHT.addAndGet(-held.get());
    }
  }

  private static boolean reserve(java.util.concurrent.atomic.AtomicLong held, long n) {
    if (INFLIGHT.addAndGet(n) > INFLIGHT_MAX) {
      INFLIGHT.addAndGet(-n);
      return false;
    }
    held.addAndGet(n);
    return true;
  }

  private static final java.util.concurrent.atomic.AtomicLong INFLIGHT = new java.util.concurrent.atomic.AtomicLong();
  private static final long INFLIGHT_MAX = 96L << 20;

  private String pushReserved(String path, java.io.InputStream body, long length, long max, java.util.concurrent.atomic.AtomicLong held)
      throws IOException {
    java.io.ByteArrayOutputStream buf = new java.io.ByteArrayOutputStream((int) Math.max(0, Math.min(length, 1 << 20)));
    byte[] chunk = new byte[1 << 16];
    long left = length >= 0 ? length : max + 1;
    while (left > 0) {
      int n = body.read(chunk, 0, (int) Math.min(chunk.length, left));
      if (n < 0) break;
      if (length < 0 && !reserve(held, 3L * n)) throw new PushRefused(503, "busy: other uploads are using the server's memory, try again");
      buf.write(chunk, 0, n);
      left -= n;
      if (buf.size() > max) throw new PushRefused(413, "too large (limit " + serve.maxPushMb + " MB a file)");
    }
    if (length >= 0 && buf.size() != length) throw new PushRefused(400, "the body ended early");
    synchronized (this) {
      if (pushedBytes + buf.size() > serve.maxPushTotalMb << 20) {
        throw new PushRefused(413, "this session has taken its " + serve.maxPushTotalMb + " MB of files");
      }
      pushedBytes += buf.size();
    }
    String reply = ask("devpush " + path + " " + java.util.Base64.getEncoder().encodeToString(buf.toByteArray()), 30_000);
    if (!reply.startsWith("ok ")) {
      synchronized (this) {
        pushedBytes -= buf.size();
      }
      throw new PushRefused(422, reply.startsWith("error: ") ? reply.substring(7) : reply);
    }
    String[] v = reply.split(" ");
    lastInput = System.currentTimeMillis();
    logLine("[serve] file from the tab: " + v[1] + " (" + v[2] + " bytes)");
    return "{\"path\":" + Http.q(v[1]) + ",\"size\":" + v[2] + "}";
  }

  /** An upload or download the server refuses, with the HTTP status to answer. */
  static final class PushRefused extends IOException {
    final int status;

    PushRefused(int status, String why) {
      super(why);
      this.status = status;
    }
  }

  /** Where this session's recordings are written: the instance's own out folder in a beam sandbox, else the server's. */
  private Path recDir() {
    if (serve.beam) return instancePid > 0 ? serve.state.resolve("beam/out/" + instancePid + "/rec") : null;  // the kernel-confirmed pid, not the app-reported one
    return serve.logs.resolve("rec-" + id);
  }

  /** The folder a finished beam session's recordings are moved to (logs age out with it). */
  private Path keptRecDir() {
    return serve.logs.resolve("rec-" + id);
  }

  /**
   * The recording file, if this session made it and it is written (the instance moves it into place when complete).
   * A beam app can write its own out folder, so a file there is never opened by the agent as it stands: it is copied
   * (without following links) into the agent's folder and that copy is served.
   */
  Path recording(String rid) {
    if (!rid.matches("[0-9a-f]{12}") || !recordings.contains(rid)) return null;
    java.nio.file.LinkOption nf = java.nio.file.LinkOption.NOFOLLOW_LINKS;
    Path kept = keptRecDir().resolve(rid + ".apkrec");
    if (Files.isRegularFile(kept, nf)) return kept;
    Path d = recDir();
    if (d == null) return Files.isRegularFile(kept, nf) ? kept : null;
    if (!serve.beam) {
      Path f = d.resolve(rid + ".apkrec");
      return Files.isRegularFile(f, nf) ? f : null;
    }
    return copyOut(d, rid + ".apkrec", false) ? kept : null;
  }

  private final java.util.Set<String> failedCopies = java.util.concurrent.ConcurrentHashMap.newKeySet();
  private final java.util.Map<String, CompletableFuture<Boolean>> copying = new java.util.concurrent.ConcurrentHashMap<>();
  private static final java.util.concurrent.Semaphore COPIERS = new java.util.concurrent.Semaphore(4);

  private static boolean awaitCopy(CompletableFuture<Boolean> existing) {
    try {
      return Boolean.TRUE.equals(existing.get(30, TimeUnit.SECONDS));
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      return false;
    } catch (Exception e) {
      return false;
    }
  }

  /** Copies one recording out of a beam instance's folder into the agent's own, never following a link. */
  private boolean copyOut(Path dir, String name, boolean waitForSlot) {
    java.nio.file.LinkOption nf = java.nio.file.LinkOption.NOFOLLOW_LINKS;
    Path kept = keptRecDir().resolve(name);
    if (Files.isRegularFile(kept, nf)) return true;
    if (failedCopies.contains(name)) return false;
    CompletableFuture<Boolean> existing = copying.get(name);
    if (existing != null) return awaitCopy(existing);
    Path parent = dir.getParent();
    Path f = dir.resolve(name);
    if ((parent != null && Files.isSymbolicLink(parent)) || Files.isSymbolicLink(dir) || !Files.isRegularFile(f, nf)) {
      return Files.isRegularFile(kept, nf);
    }
    // Java cannot open without blocking, so a worker stuck on a pipe cannot be stopped. Each worker holds one of a few
    // slots until it has really finished (not until its caller gave up), one recording is copied by one worker at a
    // time, and a recording whose copy timed out is not tried again. Callers racing an in-flight copy wait for it so a
    // restart or shutdown never discards the source before the copy lands in keptRecDir().
    CompletableFuture<Boolean> own = new CompletableFuture<>();
    existing = copying.putIfAbsent(name, own);
    if (existing != null) return awaitCopy(existing);
    if (Files.isRegularFile(kept, nf)) {
      copying.remove(name, own);
      own.complete(true);
      return true;
    }
    boolean slot;
    try {
      slot = waitForSlot ? COPIERS.tryAcquire(5, TimeUnit.SECONDS) : COPIERS.tryAcquire();
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      slot = false;
    }
    if (!slot) {
      copying.remove(name, own);
      own.complete(false);
      return false;
    }
    Path tmp = null;
    CompletableFuture<Void> job = null;
    boolean ok = false;
    boolean deferredCleanup = false;
    try {
      Files.createDirectories(keptRecDir());
      Path t = Files.createTempFile(keptRecDir(), ".copy", ".tmp");
      tmp = t;
      java.util.concurrent.atomic.AtomicBoolean cancelled = new java.util.concurrent.atomic.AtomicBoolean();
      job = CompletableFuture.runAsync(() -> {
        try (java.io.InputStream in = Files.newInputStream(f, nf)) {
          if (!cancelled.get()) Files.copy(in, t, StandardCopyOption.REPLACE_EXISTING);
        } catch (IOException e) {
          throw new java.io.UncheckedIOException(e);
        }
      }, r -> Thread.ofVirtual().start(r));
      job.whenComplete((v, e) -> COPIERS.release());
      try {
        job.get(30, TimeUnit.SECONDS);
      } catch (java.util.concurrent.TimeoutException e) {
        failedCopies.add(name);
        cancelled.set(true);
        deferredCleanup = true;
        job.whenComplete((v, ex) -> {
          copying.remove(name, own);
          try {
            Files.deleteIfExists(t);
          } catch (IOException ignored) {
            // left for the sweep
          }
        });
        return false;
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        cancelled.set(true);
        deferredCleanup = true;
        job.whenComplete((v, ex) -> {
          copying.remove(name, own);
          try {
            Files.deleteIfExists(t);
          } catch (IOException ignored) {
            // left for the sweep
          }
        });
        return false;
      } catch (Exception e) {
        Files.deleteIfExists(t);
        ok = Files.isRegularFile(kept, nf);
        return ok;
      }
      Files.move(t, kept, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
      ok = true;
      return true;
    } catch (IOException e) {
      if (tmp != null) {
        try {
          Files.deleteIfExists(tmp);
        } catch (IOException ex) {
          // left for the sweep
        }
      }
      ok = Files.isRegularFile(kept, nf);
      return ok;
    } finally {
      if (job == null) COPIERS.release();
      if (!deferredCleanup) copying.remove(name, own);
      own.complete(ok);
    }
  }

  /** After a beam instance exits: its recordings from the sandbox's out folder to the logs folder (copied, links refused). */
  private void keepRecordings() {
    claimCrashBundle();
    keepBeamRecordings();
    // A bundle the agent could not copy out is not offered: the folder it is in goes with the instance.
    if (serve.beam && crashRec != null && !Files.isRegularFile(keptRecDir().resolve(crashRec + ".apkrec"), java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
      recordings.remove(crashRec);
      crashRec = null;
    }
  }

  /** Copies every saved recording out of a beam instance's folder before it is moved and discarded. */
  private void keepBeamRecordings() {
    Path d = serve.beam ? recDir() : null;
    java.nio.file.LinkOption nf = java.nio.file.LinkOption.NOFOLLOW_LINKS;
    if (d == null || (d.getParent() != null && Files.isSymbolicLink(d.getParent())) || Files.isSymbolicLink(d) || !Files.isDirectory(d, nf)) {
      return;
    }
    // A stopping or restarting thread may already be interrupted (e.g. endInstance after a tab closed): clear the flag
    // across the copy loop so one interrupt does not abort every remaining recording, then restore it on return.
    boolean wasInterrupted = Thread.interrupted();
    try {
      for (String rid : recordings) {
        String name = rid + ".apkrec";
        if (!copyOut(d, name, true) && Files.isRegularFile(d.resolve(name), nf)) {
          logLine("[beam] could not keep recording " + rid + " before discarding the instance's folder");
        }
        if (Thread.interrupted()) wasInterrupted = true;
      }
    } finally {
      if (wasInterrupted) Thread.currentThread().interrupt();
    }
  }

  /**
   * The instance has gone: if it saved its crash bundle (it only does for a crash, with a channel on), it is one of this
   * session's recordings now, named in the tab's end message and downloaded like a `rec save` one (issue 516). Only a
   * regular file of that name in the session's own recordings folder counts; a beam app can write there, but only a
   * file it could have made anyway.
   */
  private void claimCrashBundle() {
    Path d = recDir();
    if (d == null || !(serve.beam || serve.allowRec)) return;
    if (serve.beam && (Files.isSymbolicLink(d.getParent()) || Files.isSymbolicLink(d))) return;
    Path f = d.resolve(crashRid + ".apkrec");
    if (!Files.isRegularFile(f, java.nio.file.LinkOption.NOFOLLOW_LINKS)) return;
    recordings.add(crashRid);
    crashRec = crashRid;
  }

  /** What a download needs after the session ends: the key and origin (beam), the ids, and where they are. */
  record Kept(String key, String site, java.util.Set<String> rids, Path dir) {}

  Kept kept() {
    return recordings.isEmpty() ? null : new Kept(fileKey, site, new java.util.HashSet<>(recordings), keptRecDir());
  }

  /**
   * What a tab's `shell` message may run (issue 397): `off` (serve --no-shell), `limited` (am start, am broadcast and
   * settings get|put for the app's own package: TabShell in the instance checks the line), or `full`, the whole adb
   * shell, only in a beamed session that asked for adb (`"adb": true`) on a Mac whose owner allows it
   * (`apksim beam config allow-adb on`, read again at each command).
   */
  static final String ADB_MARKER = "--beam-adb";

  /**
   * The agent's own marker for a device session (issue 626): `--beam-device SERIAL` in the grant's launch, never a
   * page's (Catalog.launchOptions does not take it). The session's screen and input are that device's.
   */
  static final String DEVICE_MARKER = "--beam-device";
  /** The agent's own mark of a device start that asked for the network inspector while its owner allows it (issue 707). */
  static final String DEVICE_INSPECT = "--beam-device-inspect";
  /** What the bridge last said of the device's inspector (its `[device-inspect]` line): the page's `d {"inspectDevice":...}`. */
  private volatile String deviceInspect;
  private final java.util.concurrent.locks.ReentrantLock deviceInspectSend = new java.util.concurrent.locks.ReentrantLock();

  /** The device inspector's state as JSON, or null before the bridge has said. */
  String deviceInspectJson() {
    return deviceInspect;
  }

  /** Why the device bridge ended, from its own `[apksim] exit N: REASON` line (issue 626). */
  private volatile String deviceExit;

  /** The device this session runs on, or null for a simulated one. */
  String deviceSerial() {
    if (!serve.beam) return null;
    List<String> l = app.launch();
    int i = l.indexOf(DEVICE_MARKER);
    return i >= 0 && i + 1 < l.size() && l.get(i + 1).matches(DeviceHandoff.SERIAL) ? l.get(i + 1) : null;
  }

  /** What only a simulated device has (issue 626): refused in a device session, with a word on why. */
  static final java.util.Set<String> SIMULATOR_ONLY = java.util.Set.of("device", "viewport", "window", "camera", "sensor", "sysfs",
      "fold", "inspect", "rec", "keep", "appearance", "locale", "fontscale", "animscale", "permission", "audio", "video",
      "rotary", "ambient", "detach", "attach", "handoff", "tile", "whs", "car", "xr", "glasses", "watch", "complication", "watchface", "widget");

  /** The bridge's command line: this JVM's java and class path, which have DeviceBridge. */
  private List<String> deviceCommand(Path apk) throws IOException {
    String java = ProcessHandle.current().info().command().orElse("java");
    String pkg = DeviceTarget.packageOf(apk);
    if (pkg == null) throw new IOException("cannot read the build's package name");
    // With the inspector the bridge holds the network engine and the exchanges it keeps (bodies up to 32 MB together). Out
    // of memory it ends at once rather than run on without the thread that died: a proxy that stopped answering leaves
    // the device without network, and the agent puts the device's setting back as soon as the bridge is gone.
    List<String> c = new ArrayList<>(List.of(java, "-XX:TieredStopAtLevel=1"));
    c.addAll(inspecting() ? List.of("-Xmx256m", "-XX:+ExitOnOutOfMemoryError") : List.of("-Xmx64m"));
    c.addAll(List.of("-cp", System.getProperty("java.class.path"), DeviceBridge.class.getName(), "--serial", deviceSerial(), "--package", pkg));
    // The whole shell on the device only for a start that asked for adb while the owner allows it (Session.wantsAdb).
    if (wantsAdb()) c.add("--full-shell");
    // Issue 707: the network inspector, with the agent's folder for its CA and the proxy setting's marker.
    if (inspecting()) {
      c.addAll(List.of("--inspect", serve.state.resolve("beam").toString(), "--apk", apk.toString(), "--inspect-rules", String.valueOf(serve.inspectMaxRules)));
    }
    List<String> l = app.launch();
    int a = l.indexOf("--activity");
    if (a >= 0 && a + 1 < l.size()) {
      String act = l.get(a + 1);
      if (act.contains("/")) act = act.substring(act.indexOf('/') + 1);
      if (act.startsWith(".")) act = pkg + act;
      c.addAll(List.of("--activity", act));
    }
    return c;
  }

  /** Whether this session's instance gets an adb device: a beamed one that asked, on a Mac whose owner allows it. */
  boolean wantsAdb() {
    return serve.beam && serve.store != null && app.launch().contains(ADB_MARKER) && serve.store.allowAdbNow();
  }

  String shellMode() {
    if (serve.artBeam()) return "off";  // ART has only a full shell
    // The full shell only for a session whose start asked for adb, while the owner still allows it (read at each use).
    if (serve.beam) return wantsAdb() ? "full" : "limited";
    return serve.noShell ? "off" : "limited";
  }

  /** The adb device's port of a beamed session that asked for one and may have it (`"adb": true`), else 0. */
  volatile int adbPort;
  private final java.util.concurrent.Semaphore shells = new java.util.concurrent.Semaphore(4);

  /**
   * `shell ID LINE` from the tab: an `adb shell` command line run in the session's instance without an adb device, and
   * answered `a {"id", "status", "out"}` (what it printed, at most 256 KB, and `"truncated": true` when there was more) or `a {"id", "error"}`. The line goes to the
   * instance as base64 (`tabshell`), which decides what a limited one may be; at most four run at once, each on a
   * control connection of its own so that one that waits holds up no input.
   */
  private void shellCommand(String text) {
    java.util.regex.Matcher m = Pattern.compile("shell ([A-Za-z0-9_-]{1,24}) ([^\\p{Cntrl}]{1,4000})").matcher(text.strip());
    if (!m.matches()) {
      ws.sendText("r refused: shell (shell ID LINE: an id of letters, digits, _ and -, then one line of at most 4000 characters)");
      return;
    }
    String sid = m.group(1), line = m.group(2), mode = shellMode();
    String head = "a {\"id\":" + Http.q(sid);
    if (mode.equals("off")) {
      ws.sendText(head + ",\"error\":\"this server does not allow shell commands (--no-shell)\"}");
      return;
    }
    Integer p = port.getNow(null);
    if (p == null || ended) {
      ws.sendText(head + ",\"error\":\"the app is not up yet\"}");
      return;
    }
    if (!shells.tryAcquire()) {
      ws.sendText(head + ",\"error\":\"four shell commands are already running in this session\"}");
      return;
    }
    lastInput = System.currentTimeMillis();
    Thread.ofVirtual().name("serve-shell-" + id).start(() -> {
      String answer;
      try (Socket s = connect(p)) {
        s.setSoTimeout(75_000);
        PrintWriter w = new PrintWriter(new java.io.OutputStreamWriter(s.getOutputStream(), StandardCharsets.UTF_8), false);
        w.print("tabshell " + mode + " " + java.util.Base64.getEncoder().encodeToString(line.getBytes(StandardCharsets.UTF_8)) + "\n");
        w.flush();
        String r = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.UTF_8)).readLine();
        String[] f = r == null ? new String[0] : r.split(" ", -1);
        boolean cut = f.length == 4 && f[3].equals("truncated");
        if ((f.length == 3 || cut) && f[0].equals("ok") && f[1].matches("-?[0-9]{1,10}")) {
          String out = new String(java.util.Base64.getDecoder().decode(f[2]), StandardCharsets.UTF_8);
          answer = head + ",\"status\":" + f[1] + ",\"out\":" + Http.q(out) + (cut ? ",\"truncated\":true}" : "}");
        } else {
          answer = head + ",\"error\":" + Http.q(r == null ? "the app ended" : r.startsWith("error: ") ? r.substring(7) : r) + "}";
        }
      } catch (java.net.SocketTimeoutException e) {
        answer = head + ",\"error\":\"no answer in 75 s\"}";
      } catch (IOException | RuntimeException e) {
        answer = head + ",\"error\":" + Http.q("the app ended (" + e.getMessage() + ")") + "}";
      } finally {
        shells.release();
      }
      ws.sendText(answer);
    });
  }

  /** `rec on|off CHANNEL...` by tokens (a repeated regex group would recurse once per word and overflow the stack). */
  private static boolean recChannels(String t) {
    if (t.length() > 200) return false;
    String[] w = t.split(" ");
    if (w.length < 2 || w.length > 10 || !w[0].equals("rec") || !(w[1].equals("on") || w[1].equals("off"))) return false;
    for (int i = 2; i < w.length; i++) {
      if (!List.of("input", "logcat", "net", "db", "db+values", "screen", "all").contains(w[i])) return false;
    }
    return true;
  }

  /** `rec on|off [CHANNEL...]`, `rec checkpoint now`, `rec save [SECONDS]` from the tab; never a file name of its own. */
  private void recCommand(String t) {
    if (serve.artBeam()) {
      ws.sendText("r refused: rec (unavailable with beam --engine art)");
      return;
    }
    if (!serve.beam && !serve.allowRec) {
      ws.sendText("r refused: rec (the server does not allow recordings: --allow-rec)");
      return;
    }
    lastInput = System.currentTimeMillis();  // a tab using the recorder is someone using the session
    String cmd = null;
    String id2 = null;
    if (recChannels(t) || t.equals("rec checkpoint now")) {
      cmd = t;
    } else if (t.matches("rec save( [1-9][0-9]{0,3})?")) {
      Path dir = recDir();
      if (dir == null) {
        ws.sendText("r rec: error: the app is not up yet");
        return;
      }
      if (!dir.toString().matches("\\S+")) {
        ws.sendText("r rec: error: the state folder's path has white space, which a control command cannot carry");
        return;
      }
      id2 = newRid();
      try {
        Files.createDirectories(dir);
      } catch (IOException e) {
        ws.sendText("r rec: error: " + e.getMessage());
        return;
      }
      String secs = t.length() > 8 ? t.substring(9) : "";
      cmd = "rec save " + (secs.isEmpty() ? "" : secs + " ") + dir.resolve(id2 + ".apkrec");
    }
    if (cmd == null) {
      ws.sendText("r refused: " + t);
      return;
    }
    final String rid = id2;
    if (rid != null) recordings.add(rid);
    send(cmd, r -> {
      if (rid != null && r.startsWith("error")) recordings.remove(rid);
      ws.sendText(rid != null && !r.startsWith("error") ? "r rec: saved " + rid : "r rec: " + r.replace(serve.state.toString(), "~"));
    });
  }

  /**
   * The control command a tab may send, normalised, or null. Only input and device settings: never commands that read
   * or write files on this machine (shot, record, pick, ...) or end the instance.
   */
  static String check(String text) {
    if (text.length() > 4000) return null;
    String t = text.strip();
    if (t.matches("touch (down|move|up|cancel) " + NUM + " " + NUM)) return t;
    if (t.matches("wheel " + NUM + " " + NUM + " " + NUM)) return t;
    if (t.matches("rotary " + NUM)) return t;
    if (t.matches("ambient (on( burnin| lowbit){0,2}|off)")) return t;
    if (t.matches("watch step-goal [1-9][0-9]{0,5}")) return t;
    if (t.matches("watch weather( [a-z0-9._-]{1,16}){1,16}")) return t;
    if (t.matches("key [A-Z0-9_]{1,24}( [1-9])?( (ctrl|shift|alt|meta)){0,4}")) return t;
    if (t.matches("back|home|resume")) return t;
    // The tab's display pace (SimWindow.remoteVsync): only how this tab's instance times its frames.
    if (t.matches("vsync [0-9]{4,5} -?[0-9]{1,5}")) {
      // The instance's own limits (SimWindow.remoteVsync): it is not answered, so what it would refuse is refused here.
      String[] v = t.split(" ");
      int period = Integer.parseInt(v[1]), shift = Integer.parseInt(v[2]);
      return period >= 4000 && period <= 50000 && Math.abs(shift) <= period ? t : null;
    }
    // A frame rate cap: the page asks for 1 while it is hidden (it shows nothing) and 120 when it is back.
    if (t.matches("maxfps ([1-9]|[1-9][0-9]|1[01][0-9]|120)")) return t;
    if (t.matches("rotate (left|right|portrait|landscape)")) return t;
    if (t.matches("appearance (dark|light|toggle)")) return t;
    if (t.matches("device (" + String.join("|", DEVICES) + ")")) return t;
    if (t.matches("fold (open|half|closed|toggle|angle (1[0-7][0-9]|180|[1-9]?[0-9]))")) return t;
    if (t.matches("permission (allow|deny)")) return t;
    if (t.matches("locale [a-z]{2,3}(-[A-Z]{2})?")) return t;
    if (t.matches("fontscale (0\\.85|1|1\\.0|1\\.15|1\\.3|1\\.5|1\\.8|2|2\\.0)")) return t;
    // Not `audio off` / `video off`: those change the decoder list, so they are launch-only.
    if (t.matches("(?:audio (?:on|mute)|video (?:on|blank))")) return t;
    if (t.matches("animscale (0|0\\.5|1|1\\.5|2|5|10|toggle)")) return t;
    // What the fake camera sees (--camera fake), never `camera image PATH`: a tab names no host file.
    if (t.matches("camera (pattern|off)")) return t;
    // The simulated sensors' values (Sensors): numbers only, no sensor taken away.
    if (t.matches("sensor (shake( [0-9]{1,5})?|tilt " + NUM + " " + NUM + "|(accel|gyro) " + NUM + " " + NUM + " " + NUM
        + "|(light|pressure|humidity|temperature) " + NUM + "|proximity (near|far|" + NUM + ")|steps \\+?" + NUM + "|heart-rate (" + NUM + "|off)|worn (yes|no)|reset)")) return t;
    // A hardware state file under /sys (SysFiles, in the instance's own scratch folder): set or clear one, never read.
    if (t.startsWith("sysfs ")) {
      String u = t.replaceAll(" +", " ");  // the command splits on spaces: a run of them is one
      String[] w = u.split(" ", 4);
      boolean clear = w.length == 3 && w[1].equals("clear") && dev.apksim.SysFiles.validPath(w[2]);
      boolean set = w.length >= 3 && !w[1].equals("clear") && dev.apksim.SysFiles.validPath(w[1])
          && u.length() - w[0].length() - w[1].length() - 2 <= 128 && !u.chars().anyMatch(c -> c < 0x20 || c == 0x7f);
      return clear || set ? u : null;
    }
    // The count of the app's failed requests (NetFailures), whether or not the inspector runs: read only, so no `clear`
    // (the count is the instance's, which crawl.py and the control channel read too). Answered as `r network: N failed: ...`.
    if (t.equals("network failures")) return t;
    if (t.matches("open [a-zA-Z][a-zA-Z0-9+.-]*:[^\\s\\p{Cntrl}]{1,2000}")) return t;
    // A sign-in the tab hands over (a saved account), found by the fields' labels (Autofill.given), and where it is.
    // Only URL-encoded characters: no space, so it stays one argument. The instance logs its length, never its text.
    if (t.matches("autofill( off| fill [A-Za-z0-9%._~*+=&-]{1,3900})?")) return t;
    // A tap on the element showing TEXT, as `touch` taps a point: one line of printable text.
    if (t.startsWith("tap-text ")) {
      String s = t.substring(9).replaceAll("[\\p{Cntrl}\\s]+", " ").strip();
      return s.isEmpty() ? null : "tap-text " + s;
    }
    if (t.startsWith("type ")) {
      // Control commands are one line, split on spaces: runs of white space become one space.
      String s = t.substring(5).replaceAll("[\\p{Cntrl}\\s]+", " ").strip();
      return s.isEmpty() ? null : "type " + s;
    }
    return null;
  }

  /** The settings a kept session records (BeamStore.Leaving): as the tab last set them, not as it started. */
  private void trackSetting(String cmd) {
    if (cmd.startsWith("appearance ")) {
      String v = cmd.substring(11);
      if (v.equals("toggle")) v = "dark".equals(options.get("appearance")) ? "light" : "dark";
      options.put("appearance", v);
    } else if (cmd.startsWith("locale ")) {
      options.put("locale", cmd.substring(7));
    } else if (cmd.startsWith("fontscale ")) {
      options.put("fontscale", cmd.substring(10));
    } else if (cmd.startsWith("audio ") || cmd.startsWith("video ")) {
      int sep = cmd.indexOf(' ');
      options.put(cmd.substring(0, sep), cmd.substring(sep + 1));
    } else if (cmd.startsWith("animscale ")) {
      options.put("animscale", cmd.substring(10));
    } else if (cmd.equals("logcat on") || cmd.equals("logcat off")) {
      options.put("logcat", cmd.equals("logcat on") ? "1" : "0");  // an app's restart keeps it (issue 710)
    }
  }

  /**
   * What only a tab of `apksim beam` may send besides {@link #check} (docs/beam.md, phase 3): the display sized to its
   * stage (`device WxH@D`, dp and density, 160-4096 dp a side and at most 4096 px, as --device-size takes), the Mac
   * window shown or hidden ("Show in Simulator"). The instance is the visitor's own: a size costs their memory, not a
   * server's.
   */
  static String checkBeam(String text) {
    String t = text.strip();
    java.util.regex.Matcher m = java.util.regex.Pattern.compile("device (\\d{3,4})x(\\d{3,4})@(\\d(?:\\.\\d{1,3})?)").matcher(t);
    if (m.matches()) {
      int w = Integer.parseInt(m.group(1)), h = Integer.parseInt(m.group(2));
      double d = Double.parseDouble(m.group(3));
      if (w < 160 || h < 160 || w > 4096 || h > 4096 || d < 0.75 || d > 4 || w * d > 4096 || h * d > 4096) return null;
      return t;
    }
    if (t.matches("window (front|hide)")) return t;
    return null;
  }

  private void send(String cmd, Consumer<String> onReply) {
    synchronized (replies) {
      if (ended) return;
      Consumer<String> c = onReply == null ? r -> {} : onReply;
      if (controlOut == null) {
        // Before the instance is up (the APK downloading, the app launching): kept, in order, and sent once it is, so
        // a setting changed meanwhile (dark mode, locale, device) is not lost. Bounded: a tab cannot queue without end.
        if (early.size() < 200) early.add(Map.entry(cmd, c));
        return;
      }
      replies.add(c);
      controlOut.println(cmd);
    }
  }

  /** Commands the tab sent before the control connection was open. Guarded by replies. */
  private final List<Map.Entry<String, Consumer<String>>> early = new ArrayList<>();

  private void readReplies() {
    try (BufferedReader r = new BufferedReader(new InputStreamReader(control.getInputStream(), StandardCharsets.UTF_8))) {
      for (String line; (line = r.readLine()) != null; ) {
        Consumer<String> c;
        synchronized (replies) {
          c = replies.poll();
        }
        if (c != null) c.accept(line);
      }
    } catch (IOException e) {
      // the instance went away
    }
  }

  private void onStats(String reply) {
    for (String kv : reply.split(" ")) {
      int eq = kv.indexOf('=');
      if (eq < 0) continue;
      String k = kv.substring(0, eq);
      String v = kv.substring(eq + 1);
      try {
        switch (k) {
          case "heapUsedMb" -> heapMb = Integer.parseInt(v);
          case "pid" -> pid = Long.parseLong(v);
          default -> {
          }
        }
      } catch (NumberFormatException e) {
        // an older instance
      }
    }
    rssMb = Serve.rssMb(pid);
    ws.sendText("s " + json());
  }

  private final java.util.concurrent.atomic.AtomicBoolean ticking = new java.util.concurrent.atomic.AtomicBoolean();

  /**
   * Called every few seconds from serve's one timer: stats, and the idle timeout. The work runs on a thread of this
   * session's own, as anything written to a tab may block (a tab that stopped reading) and the timer serves them all.
   */
  /** WebSocket pings at this interval (WebSocket#ping), under the 60-100 s idle limits of common proxies. */
  static final long PING_MS = 20_000;
  private volatile long lastPing = System.currentTimeMillis();
  private final java.util.concurrent.atomic.AtomicBoolean pinging = new java.util.concurrent.atomic.AtomicBoolean();

  void tick() {
    if (ended || tabGone) return;  // a detached session whose tab left is the window's: no tab to ping or tell
    if (viewers != null) viewers.tick();
    // The idle deadline first, apart from stats: a stats request stuck behind an app that stopped reading commands
    // must not keep the session alive. Not for a detached session: input in the window never reaches the agent.
    boolean replay = replaying;
    if (replay ? System.nanoTime() - replayDeadline >= 0
        : !detached && System.currentTimeMillis() - lastInput > serve.idleSeconds * 1000L) {
      if (idleStop.compareAndSet(false, true)) {
        Thread.ofVirtual().name("serve-stop-" + id).start(() -> {
          if (replay) stop("error", "replay did not reach the selected time before its deadline");
          else stop("idle", "stopped after " + serve.idleSeconds + " s without input");
        });
      }
      return;
    }
    // Pings on a thread of their own, one at a time: a tab that stopped reading blocks its write, and this runs on the
    // timer every session shares.
    long now = System.currentTimeMillis();
    if (now - lastPing >= PING_MS && pinging.compareAndSet(false, true)) {
      lastPing = now;
      Thread.ofVirtual().name("serve-ping-" + id).start(() -> {
        try {
          ws.ping();
          for (Outbox w : inspectors) w.ping();
        } finally {
          pinging.set(false);
        }
      });
    }
    if (!ticking.compareAndSet(false, true)) return;
    Thread.ofVirtual().name("serve-tick-" + id).start(() -> {
      try {
        send("stats", this::onStats);
      } finally {
        ticking.set(false);
      }
    });
  }

  private final java.util.concurrent.atomic.AtomicBoolean idleStop = new java.util.concurrent.atomic.AtomicBoolean();

  String json() {
    long idle = replaying ? 0 : (System.currentTimeMillis() - lastInput) / 1000;
    return "{\"id\":" + Http.q(id) + ",\"app\":" + Http.q(app.name()) + ",\"device\":" + Http.q(device)
        + ",\"pid\":" + pid + ",\"rssMb\":" + rssMb + ",\"heapMb\":" + heapMb + ",\"firstFrameMs\":" + firstFrameMillis
        + ",\"ageS\":" + (System.currentTimeMillis() - started) / 1000 + ",\"idleS\":" + idle
        + ",\"idleLimitS\":" + serve.idleSeconds + ",\"stopping\":" + ended + ",\"held\":" + held() + ",\"framesSent\":" + framesSent + ",\"mbSent\":" + (bytesSent >> 20)
        + ",\"window\":" + window() + ",\"pingRttMs\":" + Math.round(pingRttMs()) + ",\"ackRttMs\":" + Math.round(ackRttMs()) + ",\"frameMs\":" + Math.round(frameIntervalMs) + ",\"keyDrops\":" + pacerKeyDrops() + ",\"paceMs\":" + pacerPaceMs() + ",\"bitrateKbps\":" + streamBitrateKbps() + ",\"busyMs\":" + Math.round(pacerBusyMs()) + ",\"tabFrameMs\":" + Math.round(tabFrameMs())
        + ",\"stillsSent\":" + stillsSent + ",\"stillsDropped\":" + stillsDropped()
        + (viewers != null ? ",\"viewers\":" + viewers.json() : "") + "}";
  }

  // ---------------------------------------------------------------- the end

  /** Ends the instance (quit, then kill after 5 s), closes the tab's connection and erases the app's data slot. */
  void stop(String why) {
    stop("other", why);
  }

  /** As {@link #stop(String)}, with the reason the tab's `e` message names (Crash.endJson): the stop that wins says both. */
  void stop(String reason, String why) {
    synchronized (this) {
      if (ended) return;
      ended = true;
      if (replayReply != null) replayReply.complete("");
      notifyAll();
    }
    if (viewers != null) viewers.end(why == null ? "the session has ended" : "the session has ended: " + why);
    endInspectors(reason, why);
    boolean over = false;
    try {
      endInstance();
      over = true;
    } finally {
      // Only now, with the instance gone: a stopping session still counts against --max.
      serve.ended(this);
      if (!over) synchronized (this) {  // it threw: nobody is told, and awaitSocketDone's threads must still go
        told = true;
        notifyAll();
      }
    }
    // Last: tell the tab. That can block on a tab that stopped reading (a frame write holding the socket): give it two
    // seconds, then drop the connection, which frees the write, the session's thread and its connection permit.
    if (why != null) {
      Thread notice = Thread.ofVirtual().start(() -> {
        // An instance that died: its last log lines first, under the screen (bounded; the log is not a file the tab gets).
        if (abnormal) {
          List<String> lines;
          synchronized (this) {
            lines = new ArrayList<>(tail);
          }
          for (String l : lines) ws.sendText("r log: " + l);
        }
        ws.sendText("e " + Crash.endJson(reason, why, reason.equals("crash") ? crash.exception() : null, crashRec));
        ws.sendText("x " + why);
        ws.close(why.length() > 60 ? why.substring(0, 60) : why);
      });
      try {
        if (!notice.join(java.time.Duration.ofSeconds(2))) ws.abort();
      } catch (InterruptedException e) {
        ws.abort();
        Thread.currentThread().interrupt();
      }
    }
    synchronized (this) {
      told = true;
      notifyAll();
    }
    logLine("[serve] session ended" + (why == null ? "" : ": " + why));
    writeLogAccess();  // again: as new as the log's last line, so the sweep takes both together (a session may run for days)
    synchronized (this) {
      try {
        if (log != null) log.close();
      } catch (IOException e) {
        // nothing to do
      }
      log = null;
    }
    System.err.printf("[serve] session %s ended%s%n", id, why == null ? "" : " (" + why + ")");
  }

  /** Quit, then kill after 5 s; then close the connections and erase the data slot. */
  private void endInstance() {
    closeQuietly(relaywatch);  // pending requests of the app get their 502 now, not after it exits
    // A seed slot's time refreshed while the instance still holds its lock: another server's sweep of unused seed slots
    // (Serve.dropUnusedSeeds) takes only one unlocked and untouched for an hour, which a long session's slot would be
    // once its instance has gone, while this one packs it (keepData) or erases it.
    String seed = seedSlot;
    Path slot = dataDir;
    if (!serve.beam && seed != null && slot != null && slot.getFileName().toString().equals(seed + "-0")) {
      try {
        Files.setLastModifiedTime(slot, java.nio.file.attribute.FileTime.fromMillis(System.currentTimeMillis()));
      } catch (IOException | RuntimeException e) {
        // its own server's sweep still knows the session
      }
    }
    // Best effort, on its own thread: an app whose main thread hangs stops reading commands, and a write to its full
    // socket would block. Ending the process below does not wait for it, and closing the socket frees that write.
    Thread.ofVirtual().name("serve-quit-" + id).start(() -> {
      synchronized (replies) {
        if (controlOut != null) controlOut.println("quit");
      }
    });
    Process p;
    synchronized (this) {
      p = process;
    }
    try {
      // A device's bridge puts the device back as it found it on its way out (its proxy setting first): given the time.
      if (p != null && !p.waitFor(deviceSerial() != null && inspecting() ? 30 : 5, TimeUnit.SECONDS)) {
        p.destroy();
        if (!p.waitFor(3, TimeUnit.SECONDS)) p.destroyForcibly();
      }
      // Issue 707: a bridge that died without putting the device's proxy setting back left its marker: done from here.
      if (deviceSerial() != null && inspecting()) DeviceProxyGuard.recover(serve.deviceProxyDir());
      // A warm launch runs in the standby's JVM, outside our child's process tree: make sure it has gone too. That
      // JVM as the kernel knows it (the control port's listener), else the one the instance's output named if its own
      // launch.info says it launched this APK: the output alone is the app's to write, and could name any process.
      long jvm = instancePid > 0 ? instancePid : pid;
      if (jvm > 0 && (jvm == instancePid || launched(serve, jvm, app.path()))) {
        ProcessHandle.of(jvm).ifPresent(h -> {
          try {
            h.onExit().get(5, TimeUnit.SECONDS);
          } catch (Exception e) {
            h.destroyForcibly();
          }
        });
      }
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    }
    closeQuietly(control);
    closeQuietly(stream);
    closeQuietly(netwatch);
    closeQuietly(relaywatch);
    closeQuietly(hostwatch);
    closeQuietly(audiowatch);
    keepRecordings();
    if (port.isDone() && !port.isCompletedExceptionally()) BRIDGE_TOKENS.remove(port.join(), bridgeToken);
    // The data slot is announced on the instance's output: read it to the end (the process has gone, so the end comes)
    // before erasing, or an app that died just after taking its slot would leave it behind.
    Thread reading = logReader;
    if (reading != null) {
      try {
        reading.join(5000);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
    }
    if (serve.beam && !serve.artBeam()) beamCaches();
    eraseData();
  }

  /**
   * A beamed instance's caches (`STATE/beam/out/<pid>`, BeamSandbox) into its build's cache: only that build's, so what
   * an app wrote there can reach no other app. Translated classes as regular files named as the cache names them, never
   * a link; the APK cache entry of this build's file as a whole (a link in it stays a link: the next instance's sandbox
   * reads nothing through it, and the agent never follows one). The out folder goes either way.
   */
  /** The PID of the process listening on this loopback port (lsof, the kernel's answer), or -1. */
  static long listenerPid(int port) {
    long proc = procListenerPid(port);
    if (proc != 0) return proc;
    try {
      Process l = new ProcessBuilder("lsof", "-nP", "-iTCP:" + port, "-sTCP:LISTEN", "-t").redirectErrorStream(true).start();
      String out = new String(l.getInputStream().readAllBytes(), StandardCharsets.UTF_8).strip();
      l.waitFor(5, TimeUnit.SECONDS);
      return out.matches("\\d{1,10}") ? Long.parseLong(out) : -1;  // one listener, or none known
    } catch (IOException | RuntimeException e) {
      return -1;
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      return -1;
    }
  }

  /**
   * Linux without lsof (the image): the process holding the socket that listens on this loopback port, from the
   * kernel's own tables (/proc/net/tcp and tcp6, then each process's descriptors). 0 where there is no /proc (the Mac:
   * lsof then), -1 when none or more than one process holds it. With a warm standby the instance is not the process
   * serve started (that is the launcher's client), so the started process's PID is no stand-in for it (issue 561).
   */
  static long procListenerPid(int port) {
    if (!Files.isReadable(Path.of("/proc/net/tcp"))) return 0;
    try {
      java.util.Set<String> inodes = new java.util.HashSet<>();
      String hexPort = String.format(":%04X", port);
      for (String table : List.of("/proc/net/tcp", "/proc/net/tcp6")) {
        Path t = Path.of(table);
        if (!Files.isReadable(t)) continue;
        for (String line : Files.readAllLines(t)) {
          String[] f = line.trim().split("\\s+");
          // sl local_address rem_address st ... inode (field 9); state 0A is LISTEN
          if (f.length > 9 && f[1].endsWith(hexPort) && f[3].equals("0A")) inodes.add(f[9]);
        }
      }
      if (inodes.isEmpty()) return -1;
      long found = -1;
      try (var procs = Files.newDirectoryStream(Path.of("/proc"), p -> p.getFileName().toString().matches("\\d+"))) {
        for (Path p : procs) {
          try (var fds = Files.newDirectoryStream(p.resolve("fd"))) {
            for (Path fd : fds) {
              String target;
              try {
                target = Files.readSymbolicLink(fd).toString();
              } catch (IOException e) {
                continue;
              }
              if (target.startsWith("socket:[") && inodes.contains(target.substring(8, target.length() - 1))) {
                long pid = Long.parseLong(p.getFileName().toString());
                if (found > 0 && found != pid) return -1;
                found = pid;
                break;
              }
            }
          } catch (IOException | RuntimeException e) {
            // another user's process, or gone (DirectoryIteratorException when it exits mid-listing)
          }
        }
      }
      return found;
    } catch (IOException | RuntimeException e) {
      return -1;
    }
  }

  /**
   * A beamed JVM's crash report (`-XX:ErrorFile` in its scratch, the only place it may write): first renamed into the
   * agent's own folder (a link moves as a link), then read only if it is a regular file, so the app cannot have the
   * agent read another file through a link and show its comment lines to the page.
   */
  private List<String> beamHsErr() {
    long bp = instancePid;
    if (bp <= 0) return List.of();
    Path src = serve.state.resolve("tmp").resolve(Long.toString(bp)).resolve("hs_err_pid" + bp + ".log");
    Path dir = serve.state.resolve("beam/import").resolve("crash-" + bp + "-" + Long.toHexString(System.nanoTime()));
    try {
      if (!Files.exists(src, java.nio.file.LinkOption.NOFOLLOW_LINKS)) return List.of();
      Files.createDirectories(dir);
      Path f = dir.resolve(src.getFileName().toString());
      Files.move(src, f, java.nio.file.StandardCopyOption.ATOMIC_MOVE);
      List<String> hs = Files.isRegularFile(f, java.nio.file.LinkOption.NOFOLLOW_LINKS) ? Crash.takeHsErr(dir, bp) : List.of();
      BeamStore.deleteTree(dir);
      return hs;
    } catch (IOException | RuntimeException e) {
      BeamStore.deleteTree(dir);
      return List.of("[hs_err] unreadable: " + e.getMessage());
    }
  }

  /** {@link #listenerPid} of the instance's control port, else -1 (then a beamed one's caches are not kept). */
  private volatile long instancePid = -1;

  private static final Object BEAM_CACHE_SWAP = new Object();

  private void beamCaches() {
    keepBeamCaches(serve, instancePid, app.path(), this::logLine);
  }

  /**
   * As {@link #beamCaches} for any beamed JVM that has exited (a session's, a cache warm-up's): its out folder's caches
   * into the build's cache, for the next launch of that build.
   */
  static void keepBeamCaches(Serve serve, long pid, Path apk, java.util.function.Consumer<String> log) {
    if (pid <= 0) {
      log.accept("[beam] the instance's process was not known: its caches are not kept");
      return;
    }
    Path given = serve.state.resolve("beam/out").resolve(Long.toString(pid));
    String build = serve.catalog.buildHash(apk);
    // Out of the instance's reach first: renamed into the agent's own folder, which no beamed instance may write (a
    // child process the app left running could otherwise swap a folder for a link while this reads it), then used only
    // if what arrived is a real folder. Renaming a link moves the link, never what it names.
    Path out = serve.state.resolve("beam/import").resolve(Long.toString(pid) + "-" + Long.toHexString(System.nanoTime()));
    try {
      if (!Files.exists(given, java.nio.file.LinkOption.NOFOLLOW_LINKS)) return;
      Files.createDirectories(out.getParent());
      Files.move(given, out, java.nio.file.StandardCopyOption.ATOMIC_MOVE);
      // A move keeps its time, which the sweep reads (it removes what an ended agent left an hour ago): now, so a
      // session that ran for hours is not swept while this reads it. A link stays untouched (NOFOLLOW below).
      if (Files.isDirectory(out, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
        Files.setLastModifiedTime(out, java.nio.file.attribute.FileTime.fromMillis(System.currentTimeMillis()));
      }
    } catch (IOException | RuntimeException e) {
      log.accept("[beam] could not take the instance's caches: " + e);
      return;
    }
    if (!Files.isDirectory(out, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
      try {
        Files.deleteIfExists(out);
      } catch (IOException e) {
        // the sweep's
      }
      return;
    }
    try {
      Path apkCache = out.resolve("apk-cache");
      if (build != null && Files.isDirectory(apkCache, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
        try (var entries = Files.newDirectoryStream(apkCache)) {
          for (Path e : entries) {
            if (!e.getFileName().toString().matches(build + "\\.apk-[0-9a-f]{16}") || !Files.isDirectory(e, java.nio.file.LinkOption.NOFOLLOW_LINKS)) continue;
            // Swapped in by renames, not emptied and refilled: another session of this build starting meanwhile
            // clones `apk` (BeamSandbox.seedApkCache) and would have found it half deleted or empty.
            Path into = serve.beamCache(build).resolve("apk");
            String tag = Long.toHexString(System.nanoTime());
            Path staged = into.resolveSibling("apk.new-" + tag);
            Path old = into.resolveSibling("apk.old-" + tag);
            Files.createDirectories(staged);
            Files.move(e, staged.resolve(e.getFileName().toString()));
            boolean had;
            synchronized (BEAM_CACHE_SWAP) {  // two sessions of one build ending together
              had = Files.exists(into, java.nio.file.LinkOption.NOFOLLOW_LINKS);
              if (had) Files.move(into, old, java.nio.file.StandardCopyOption.ATOMIC_MOVE);
              Files.move(staged, into, java.nio.file.StandardCopyOption.ATOMIC_MOVE);
            }
            if (had) BeamStore.deleteTree(old);
          }
        }
      }
    } catch (IOException | RuntimeException e) {
      log.accept("[beam] could not keep the APK cache entry: " + e);
    }
    try {
      Path classes = out.resolve("classes");
      if (build != null && Files.isDirectory(classes, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
        Path into = serve.beamCache(build).resolve("classes");
        try (var runtimes = Files.newDirectoryStream(classes)) {
          for (Path rt : runtimes) {
            if (!Files.isDirectory(rt, java.nio.file.LinkOption.NOFOLLOW_LINKS) || !rt.getFileName().toString().matches("[0-9a-zA-Z-]{1,80}")) continue;
            Path dest = into.resolve(rt.getFileName().toString());
            Files.createDirectories(dest);
            int moved = 0;
            try (var files = Files.newDirectoryStream(rt)) {
              for (Path f : files) {
                String n = f.getFileName().toString();
                if (!Files.isRegularFile(f, java.nio.file.LinkOption.NOFOLLOW_LINKS) || !n.matches("[0-9a-zA-Z_.-]{1,200}\\.(pack|classes|index)")) continue;
                Files.move(f, dest.resolve(n), java.nio.file.StandardCopyOption.REPLACE_EXISTING);
                moved++;
              }
            }
            if (moved > 0) log.accept("[beam] kept " + moved + " translated class files for the next launch of this build");
          }
        }
      }
    } catch (IOException | RuntimeException e) {
      log.accept("[beam] could not keep translated classes: " + e);
    }
    SlotPack.deleteTree(out);  // never through a link
  }

  /**
   * Issue 221: a session started with `keep=KEY` runs in a seed slot (`bm<hex>`) of its own, so the slot it leaves is
   * one this server named, not one the instance's output named: what that key kept for the build's package unpacked
   * into it ("reopened": the same build; "copied": another build signed by the same key, as Android keeps an update's
   * data), else a new empty one ("new"). Another signer, or data that cannot be unpacked, starts it empty and keeps
   * nothing ("refused", "failed"), so what was kept stays as it was. Data restored from a hand-off (`restore=`) wins
   * over what was kept ("restored"). It still runs on that seed if the previous record cannot be read, but keeps nothing.
   */
  private void prepareKept(Path apk) {
    if (keepId == null) {
      if (keptState != null) {
        ws.sendText("d {\"kept\":" + Http.q(keptState) + "}");
        logLine("[serve] kept data: " + keptState + (keptState.equals("off") ? " (this server keeps nothing: --keep-max)" : " (another session has the key): nothing kept"));
      }
      return;
    }
    String state, why = null;
    try {
      keepPkg = dev.apksim.ApkCache.manifestPackage(apk);
      // The build's identity now, before it launches: a local --apps file replaced while the session runs must not
      // label this session's data as the replacement's (which could then reopen it, signed by another key).
      // Hashed here, not through the catalog's cache (keyed by size and time, which a replacement may share): with no
      // signers to compare (an unsigned build, or one whose signature cannot be read) the hash alone tells builds apart.
      launchSha = freshSha256(apk);
      try {
        launchSigners = ApkSigners.of(apk).certs();
      } catch (IOException e) {
        launchSigners = List.of();  // only this build reopens it then
      }
      // A restore already has its seed, but its save still needs a readable destination record.
      KeptStore.Found f = serve.kept.find(keepId, keepPkg);
      if (seedSlot != null) state = "restored";
      else if (f == null) state = "new";
      else {
        boolean same = launchSha.equals(f.sha256());
        // Signers compared even for the same build: the catalog's SHA-256 is cached by size and time, so a local --apps
        // file replaced with another of both could pass as the build it replaced. Another build needs known signers.
        if (!launchSigners.equals(f.signers()) || !same && f.signers().isEmpty()) {
          state = "refused";
          why = "this build is signed by another key than the one its data was kept with (an update keeps an app's data only"
              + " when the same key signs it): it starts without it, and keeps nothing";
          keepPkg = null;
        } else {
          seedSlot = serve.seedFrom(f.zip(), apk, "ks", n -> {}, n -> {});
          serve.kept.touch(keepId, keepPkg);
          state = same ? "reopened" : "copied";
        }
      }
    } catch (IOException | RuntimeException e) {
      state = "failed";
      why = seedSlot != null
          ? "it starts with the restored data, but changes will not be kept because the kept data could not be opened"
          : "its kept data could not be opened (" + e.getMessage() + "): it starts without it, and keeps nothing";
      keepPkg = null;
    }
    if (keepPkg != null && seedSlot == null) {
      byte[] rnd = new byte[6];
      new java.security.SecureRandom().nextBytes(rnd);
      String name = "ks" + HexFormat.of().formatHex(rnd);
      if (serve.holdSeed(name)) {
        seedSlot = name;
      } else {
        state = "failed";
        why = "its slot could not be held: it starts without kept data, and keeps nothing";
        keepPkg = null;
      }
    }
    keptState = state;
    ws.sendText("d {\"kept\":" + Http.q(state) + (why == null ? "" : ",\"why\":" + Http.q(why)) + "}");
    logLine("[serve] kept data: " + state + (why == null ? "" : ": " + why));
  }

  /** An APK's SHA-256, read in full now. */
  private static String freshSha256(Path apk) throws IOException {
    try (java.io.InputStream in = Files.newInputStream(apk)) {
      java.security.MessageDigest md = java.security.MessageDigest.getInstance("SHA-256");
      byte[] buf = new byte[1 << 16];
      for (int n; (n = in.read(buf)) > 0; ) md.update(buf, 0, n);
      return HexFormat.of().formatHex(md.digest());
    } catch (java.security.NoSuchAlgorithmException e) {
      throw new IOException(e);
    }
  }

  /** Issue 221: the slot this session ran in, packed into its key's store (when it ended in the slot it was given). */
  private void keepData() {
    Path expected = serve.state.resolve("cache/data").toAbsolutePath().normalize().resolve(keepPkg).resolve(seedSlot + "-0");
    if (!dataDir.toAbsolutePath().normalize().equals(expected)) {
      logLine("[serve] not kept: the app's data is not in the slot it was given");
      return;
    }
    if (launchSha == null || launchSigners == null) {
      logLine("[serve] not kept: the session's build is not known");
      return;
    }
    Path pack = null;
    try {
      pack = serve.kept.newPack(keepId, keepPkg);
      long skipped = packWithDeadline(expected, pack);
      long size = Files.size(pack);
      serve.kept.save(keepId, keepPkg, pack, launchSha, launchSigners);
      pack = null;
      logLine("[serve] kept the app's data (" + (size >> 10) + " KB)" + (skipped > 0 ? ", less " + skipped + " links or special files" : ""));
    } catch (IOException | RuntimeException e) {
      logLine("[serve] could not keep the app's data (" + e + "): what was kept before stays");
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    } finally {
      if (pack != null) {
        try {
          Files.deleteIfExists(pack);
        } catch (IOException e) {
          // swept later
        }
      }
    }
  }

  private void eraseData() {
    try {
      if (replayDir != null) serve.dropReplayDir(replayDir);
      eraseOrKeep();
    } finally {
      closeSavedLock();
      if (serve.kept != null) serve.kept.release(keepId);
      if (!serve.beam) serve.releaseSeed(seedSlot);  // packed and erased: another server's sweep may look at it now
      if (seedSlot != null) {  // its saved session may be opened again now
        serve.reopened.remove(seedSlot);
        serve.reopenedChanged.remove(seedSlot);
      }
    }
  }

  private void closeSavedLock() {
    BeamStore.SavedHold l = savedLock;
    savedLock = null;
    if (l != null) l.close();
  }

  private void eraseOrKeep() {
    eraseUnusedSeed();
    if (dataDir == null) return;
    if (serve.beam && savedId != null) {
      // Its shared hold given up first: the write-back takes the session's lock exclusively (BeamStore.writeBack).
      closeSavedLock();
      Map<String, Object> rec = serve.store.saved(savedId);
      if (rec != null && seedSlot != null && dataDir.getFileName().toString().equals(seedSlot + "-0") && serve.store.writeBack(dataDir, rec, savedChanged)) {
        logLine("[beam] what the app wrote is kept in saved session " + savedId);
        System.err.printf("[beam] session %s: saved session %s updated (%s from %s)%n", this.id, savedId, app.name(), site);
        return;
      }
      logLine("[beam] could not put the data back in saved session " + savedId + " (opened by apksim beam run meanwhile, or forgotten): kept as a new one");
    }
    if (serve.beam && keep) {
      List<String> signers;
      try {
        signers = ApkSigners.of(app.path()).certs();
      } catch (IOException | RuntimeException e) {
        signers = null;  // a newer build then needs this one still here to start on its data
      }
      String id = serve.store.save(new BeamStore.Leaving(dataDir, app.name(), serve.catalog.buildHash(app.path()), app.launch().stream().filter(x -> !"--tab-relay".equals(x) && !"--network-inspect".equals(x) && !"--no-network-inspect".equals(x) && !ADB_MARKER.equals(x)).toList(),
          deviceSpec(device), options.get("appearance"), options.get("locale"), options.get("fontscale"),
          options.get("permissions"), site, signers, launchKind, label));
      if (id != null) {
        logLine("[beam] kept on this Mac as " + id + " (apksim beam run " + id + ")");
        System.err.printf("[beam] session %s kept as %s: %s from %s%n", this.id, id, app.name(), site);
        return;
      }
      logLine("[beam] could not keep the data: erased");
    }
    if (!serve.beam && keepId != null && keepPkg != null && seedSlot != null) keepData();
    eraseSlot(serve, dataDir, this::logLine);
  }

  /**
   * A moved session's slot (phase 5) the instance did not take: the agent unpacks into the package the pack names,
   * which it cannot check against the build's (no manifest reader here), so a pack naming another package (or an
   * instance that never started) leaves its slot unused. It goes with the session, as the slot it ran in would.
   */
  private void eraseUnusedSeed() {
    SlotPack.dropSeed(serve.state, seedSlot, dataDir == null ? null : dataDir.toAbsolutePath().normalize(), this::logLine);
  }

  /**
   * Empties a data slot an instance held (a session's, or a cache warm-up's), once nothing holds its lock
   * (Storage.dataDir), within the state folder.
   */
  static void eraseSlot(Serve serve, Path dataDir, Consumer<String> logLine) {
    Path dir = dataDir.toAbsolutePath().normalize();
    // Only a slot of this server's own (serve-N, or beam-N for the agent, under the state folder's app data).
    String slotName = dir.getFileName().toString();
    if (!dir.startsWith(serve.state.resolve("cache/data").toAbsolutePath().normalize())
        || !(slotName.startsWith(serve.home + "-") || slotName.matches("(bm|ks)[0-9a-f]{12}-[0-9]+"))) return;  // bm: moved or restored data; ks: kept (serve)
    Path lockFile = dir.resolve(".lock");
    try (FileChannel ch = FileChannel.open(lockFile, StandardOpenOption.WRITE)) {
      FileLock l;
      try {
        l = ch.tryLock();
      } catch (java.nio.channels.OverlappingFileLockException e) {
        l = null;  // another session's cleanup in this process holds it
      }
      if (l == null) return;  // another instance took the slot already (with --fresh), or is erasing it
      // Through folder handles, never a link at any level (SlotPack.emptyTree): the instance may have left a process
      // writing there, which could swap a folder for a link between a walk and a delete by path.
      SlotPack.emptyTree(dir, java.util.Set.of(".lock"));
      // And what the slot kept of the device beside it (SlotDevice: its /sdcard and Settings values).
      SlotPack.deleteTree(dir.resolveSibling(dir.getFileName() + ".device"));
      l.release();
      // A seed slot's name is used once (kept, moved or restored data): its empty folder would only pile up.
      if (slotName.matches("(bm|ks)[0-9a-f]{12}-[0-9]+")) SlotPack.deleteTree(dir);
    } catch (IOException | RuntimeException e) {
      logLine.accept("[serve] could not erase " + dir + ": " + e);
    }
  }

  private static void closeQuietly(Socket s) {
    try {
      if (s != null) s.close();
    } catch (IOException e) {
      // nothing to do
    }
  }
}
