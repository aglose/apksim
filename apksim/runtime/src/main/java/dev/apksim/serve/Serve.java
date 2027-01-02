package dev.apksim.serve;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;

/**
 * `apksim serve`: APKs in a browser tab (docs/serve.md). An HTTP server with WebSocket on plain sockets, one virtual
 * thread per connection; each WebSocket is a {@link Session}, which runs one apksim instance. Runs on a plain JVM with
 * only apksim.jar: nothing here touches Robolectric or Android.
 */
public final class Serve {
  private static final String USAGE = """
      usage: apksim serve [--port N] [--bind ADDR] [--token FILE] [--max N] [--idle SECONDS] [--apps DIR|FILE]...
                          [--max-upload MB] [--max-push MB] [--allow-rec] [--allow-logcat] [--no-shell] [--issue-url TEMPLATE] [--inspect-network [optional]] [--inspect-max-rules N] [--quality Q] [--bitrate KBPS] [--codec auto|vp9|h264|jpeg] [--no-network]
                          [--inspect-forward-allow URL_PREFIX]... [--network-host-allow ADDR[:PORT]]... [--allow-origin ORIGIN]... [--warm auto|on|off] [--warm-standby 0|1] [--core-dumps] [--move-shared-data] [--in-flight N]
                          [--engine apksim|art] [--allow-share] [--max-viewers N] [--rejoin-grace SECONDS]
                          [--trust-proxy] [--public-origin URL] [--base-path /PATH] [--device-size NAME=WxH@DENSITY]...
                          [--skins DIR]... [--allow-beam] [--beam-port N] [--offer-install] [--keep-max N] [--keep-days N]
             apksim beam [--engine apksim|art] [--port N] [--max N] [--idle SECONDS] [--rejoin-grace SECONDS] [--quality Q] [--bitrate KBPS] [--codec auto|vp9|h264|jpeg]
                         [--keep-days N] [--save-sessions on|off] [--keep-saved-days N|never]
             apksim beam trust [list | allow ORIGIN | deny ORIGIN | revoke ORIGIN]
             apksim beam saved | run ID [OPTIONS] | to-device ID [OPTIONS] | forget ID | sweep | status | device-proxy
             apksim beam install [--port N] [--max N] [--agent-idle SECONDS] [--trust ORIGIN]... | uninstall   (launchd starts it when a page asks)
             apksim beam config [max N] [keep-days N] [save-sessions on|off] [keep-saved-days N|never] [rec input|all|off|CHANNELS]
                               [allow-download URL] [disallow-download URL] [allow-host ADDR[:PORT]] [disallow-host ADDR[:PORT]]
                               [env NAME=VALUE|NAME=|none] [unset-env NAME]""";
  private static final SecureRandom RANDOM = new SecureRandom();

  final Path root;
  final Path state;
  final Path launcher;
  /** `--engine art`: what runs the apps whose own launch options name no engine. */
  private boolean artEngine;

  /** Only the owner can choose the agent's engine. A server catalog may choose per app. */
  boolean art(List<String> launch) {
    if (beam) return artEngine;
    int i = launch.lastIndexOf("--engine");
    return i >= 0 && i + 1 < launch.size() ? launch.get(i + 1).equals("art") : artEngine;
  }

  boolean artBeam() {
    return beam && artEngine;
  }
  /** Sessions' logs: `STATE/serve/logs`, or `STATE/beam/logs` for the agent. */
  Path logs;
  Catalog catalog;
  int port = 8080;
  String bind = "127.0.0.1";
  String token;
  int max = 4;
  int idleSeconds = 600;
  /**
   * Issue 529: how long a session whose tab armed a hold (`hold`) outlives its socket, for the reloaded page to rejoin
   * (`/ws?rejoin=ID&hold=TOKEN`); 0 turns holds off. At most {@link #MAX_REJOIN_GRACE}.
   */
  int rejoinGraceSeconds = 15;
  static final int MAX_REJOIN_GRACE = 120;
  int quality = 80;
  /**
   * `--in-flight N`: the most frames in flight to a tab (the window is sized from the round trip, up to this). 24 covers
   * 120 fps on a 150 ms link (ceil(150 / 8.3) + 1 = 19): 8 held such a link to ~40 fps. Session's 1 MB byte budget
   * still bounds the window on a slow link.
   */
  int inFlightMax = 24;
  /** H.264 streams' bit rate in kilobits a second (`--bitrate`; the agent's default is {@link #BEAM_KBPS}). */
  int bitrateKbps = 4000;
  boolean bitrateGiven;
  /**
   * The agent's stream never leaves the Mac, so it has no network to spare: 20 Mbps gives the Shader tab 16 KB a frame
   * against 4 (fine detail in motion) for ~0.6 ms more encode, with the same pacing and latency (beam-parity.py).
   */
  static final int BEAM_KBPS = 20_000;
  /** Codec policy (`--codec auto|vp9|h264|jpeg`; `auto` lets the instance pick the best video codec the tab decodes). */
  String codecMode = "auto";

  /** Returns the comma-separated video codecs to ask the instance for, or "" for JPEG. */
  String negotiateCodec(String requested) {
    if ("jpeg".equals(codecMode) || requested == null || requested.isEmpty() || "jpeg".equals(requested)) return "";
    boolean wantsVp9 = false, wantsH264 = false;
    List<String> order = new ArrayList<>(2);
    for (String part : requested.split(",")) {
      String c = part.trim();
      if ("vp9".equals(c) && !wantsVp9) {
        wantsVp9 = true;
        order.add("vp9");
      } else if ("h264".equals(c) && !wantsH264) {
        wantsH264 = true;
        order.add("h264");
      }
    }
    if (order.isEmpty()) return "";
    if ("h264".equals(codecMode)) return wantsH264 ? "h264" : "";
    if ("vp9".equals(codecMode)) {
      if (!wantsVp9) return wantsH264 ? "h264" : "";
      return wantsH264 ? "vp9,h264" : "vp9";
    }
    return String.join(",", order);
  }
  long maxUploadMb = 300;
  /** Issue 187: a file a tab pushes into its app (MB each, MB in all per session), and whether a tab may record. */
  long maxPushMb = 16;
  long maxPushTotalMb = 64;
  boolean allowRec;
  /** `--allow-logcat` (issue 554): a tab may turn the app's Log output into the session's log. */
  boolean allowLogcat;
  /**
   * `--allow-share`: a session's tab gets a link with which others watch it, view only (docs/serve.md "Shared
   * sessions"); the link's key stands in for the server's token, for that session's screen and nothing else. It can be
   * switched while the server runs (`POST /api/share?allow=on|off`, {@link #setShare}).
   */
  volatile boolean allowShare;
  /** `--max-viewers N`: the most viewers of one session at once. */
  int maxViewers = 100;
  /** `--no-shell` (issue 397): tabs may not send `shell` (am start, am broadcast, settings get|put in their own session). */
  boolean noShell;
  /**
   * `--inspect-network`: instances run with the network inspector (`--network-inspect`) and a tab sees the app's HTTP(S)
   * exchanges and may set rules that answer or slow a URL (docs/pr-preview.md). Off by default: it shows the app's traffic.
   * `--inspect-network optional` (issue 371): only a session that asks for it (`/ws?inspect=1`) runs it.
   * With plain `--inspect-network` a session may decline it (`/ws?inspect=0`, issue 389).
   */
  boolean inspectNetwork;
  boolean inspectOptional;
  /**
   * `--inspect-forward-allow URL_PREFIX` (repeatable): where a tab's forward rule may send the app's requests (issue 363).
   * Empty by default: no forward rules.
   */
  final ForwardAllow inspectForwardAllow = new ForwardAllow();
  /** `--network-host-allow ADDR[:PORT]` (repeatable): where an app's `--network-host` may point a host (issue 429). Empty: none. */
  final HostAllow networkHostAllow = new HostAllow();
  /** `--inspect-max-rules N`: the most rules a session's inspector takes (32 by default, 1 to 256); told to the tab as `inspectMaxRules`. */
  int inspectMaxRules = dev.apksim.net.Inspector.MAX_RULES;
  /** `--issue-url TEMPLATE`: the report button also opens this new-issue page, prefilled, in the reviewer's own browser. */
  String issueUrl;
  /** Issue 221: `--keep-max N` kept sessions in all (0: none kept, the default), and the store (null on the agent). */
  int keepMax;
  KeptStore kept;
  int launchTimeoutSeconds = 180;
  boolean noNetwork;
  /** `--core-dumps`: instances may leave core files when they crash (off by default: a large app's is gigabytes). */
  boolean coreDumps;
  /** `--move-shared-data`: every instance loads 4 KB-aligned libraries with data on a code page (macOS, experimental). */
  boolean moveSharedData;
  /** `--warm`: warm each APK's cache in the background: on Linux by default, `on` also on the Mac. */
  String warm = "auto";
  /**
   * `--warm-standby 0|1` (issue 561): keep a warm-launch standby booted for the next session start. -1 (not given):
   * on, on the Mac and on Linux (`APKSIM_STANDBY=0` in serve's environment turns it off there too): a session's first
   * frame in half the time or less (516 to 222 ms in the arm64 image, 1689 to 697 ms on amd64), for ~56 MB of the
   * container's memory on arm64 (~105 MB on amd64) and 0.2-0.4% of a core while it waits. None is started while the
   * machine or its container runs short of memory (Footprint.memoryShort, checked here before each spawn and by the
   * standby before its warm-up), and a waiting one quits then; none is started or refilled while the sessions are at
   * `--max` (warmStandby). A clean stop of serve stops the standby it started, if it is still waiting.
   */
  int warmStandby = -1;
  Warmer warmer;
  /** `--device-size NAME=WxH@density`: named sizes besides the built-in devices, in the order given. */
  final Map<String, String> deviceSizes = new LinkedHashMap<>();
  boolean loopbackBind;
  private final List<String> apps = new ArrayList<>();
  /** Pages on these origins may frame serve's page and open its WebSockets and POSTs (`--allow-origin`). */
  final List<String> allowedOrigins = new ArrayList<>();
  /** Behind a reverse proxy: take X-Forwarded-Host/-Proto from a loopback peer as the request's own (`--trust-proxy`). */
  boolean trustProxy;
  /** The origin browsers reach serve at through a proxy (`--public-origin`): accepted as serve's own, used in links. */
  String publicOrigin;
  /** The path serve's page, /ws and /api/* are under (`--base-path /sim`): "" for none, else "/sim". */
  String basePath = "";
  private final Map<String, Session> sessions = new ConcurrentHashMap<>();
  /** Connections open at once (open sessions' WebSockets among them). */
  private final java.util.concurrent.Semaphore connections = new java.util.concurrent.Semaphore(128);
  private byte[] page;
  /** `/?compare=A,B`: two sessions side by side with their pixel difference (docs/pr-preview.md). */
  private byte[] comparePage;
  private final long startedAt = System.currentTimeMillis();
  /**
   * `apksim beam` (docs/beam.md): the agent that runs a browser session's app on this Mac. Loopback only, no page of
   * its own, and only for page origins its owner allowed ({@link Beam}).
   */
  boolean beam;
  /** The state folder's part (`serve`, or `beam` for the agent) and the instances' data slot name (serve-0, beam-0...). */
  String home = "serve";
  Beam agent;
  /** The agent's builds and saved sessions, and how long it keeps them (docs/beam.md, "What the Mac keeps"). */
  BeamStore store;
  /** `apksim beam --keep-days`, `--save-sessions`, `--keep-saved-days`: this run's values over the config file's. */
  private Double keepDays;
  private Boolean saveSessions;
  private Double keepSavedDays;
  /** `--allow-beam`: this server's page offers "Run on this Mac" and serves its APKs to it (docs/beam.md). */
  boolean allowBeam;
  /**
   * `--offer-install` (with `--allow-beam`): the page offers a Mac visitor with no apksim the commands that install it, and
   * moves the session there once its agent answers (docs/serve.md "Run on this Mac"). Off by default: a visitor without
   * apksim then sees nothing of beam but the menu (docs/beam.md, "What seamless means", 6).
   */
  boolean offerInstall;
  /**
   * `apksim beam --launchd` (`apksim beam install`): started by launchd on a page's first connection, with the listening
   * socket on stdin (inetd's way), and gone again after {@link #agentIdleSeconds} with no session or request.
   */
  boolean launchd;
  int agentIdleSeconds = 600;
  private volatile long lastActivity = System.currentTimeMillis();
  private final java.util.concurrent.atomic.AtomicInteger busy = new java.util.concurrent.atomic.AtomicInteger();
  private static final ThreadLocal<Boolean> statusRequest = ThreadLocal.withInitial(() -> false);
  /**
   * Issue 181: the copies of saved sessions reopened in a tab (`bm<hex>` slot name -> saved id), written back over the
   * saved slot when their session ends. One open at a time per saved session (see {@link #savedOpen}).
   */
  final Map<String, String> reopened = new ConcurrentHashMap<>();
  /** Each reopened copy's saved record `changed` when it was made (BeamStore.writeBack refuses data changed since). */
  final Map<String, Long> reopenedChanged = new ConcurrentHashMap<>();
  /** Reopened copies whose start named a `--device` in its options (issue 519): the page's device beats the saved one. */
  final Set<String> reopenedNamedDevice = ConcurrentHashMap.newKeySet();
  /** Upload grants of such starts (the copy is made once the build has arrived); one is a token, gone at its upload. */
  final Set<String> namedDeviceUploads = ConcurrentHashMap.newKeySet();
  /** `--allow-beam`: the tickets that let a visitor's agent download an app's APK from here itself (phase 2). */
  final BeamTicket tickets = new BeamTicket();
  /** The agent's port the page reaches (`--beam-port`, default {@link Beam#DEFAULT_PORT}). */
  int beamPort = Beam.DEFAULT_PORT;
  private boolean portGiven, maxGiven;

  private Serve(Path root, Path state) {
    this.root = root;
    this.state = state;
    this.launcher = root.resolve("apksim");
  }

  public static void main(String[] args) throws Exception {
    Path root = Path.of(System.getProperty("apksim.root", ".")).toAbsolutePath().normalize();
    Path state = Path.of(System.getProperty("apksim.state", root.resolve("work").toString())).toAbsolutePath().normalize();
    Serve s = new Serve(root, state);
    if (args.length > 1 && args[0].equals("--beam") && args[1].equals("trust")) {
      Beam.trustCommand(state, List.of(args).subList(2, args.length));
      return;
    }
    if (args.length > 1 && args[0].equals("--beam") && List.of("install", "uninstall").contains(args[1])) {
      System.exit(BeamLaunchd.command(s.launcher, state, args[1], List.of(args).subList(2, args.length)));
    }
    if (args.length > 1 && args[0].equals("--beam") && List.of("saved", "run", "to-device", "forget", "config", "sweep", "status", "stop", "device-proxy").contains(args[1])) {
      // The agent's own commands: its rules for saved options (a server skin's device, a skin it does not have).
      Catalog.agent = true;
      Catalog.checkLoopback = !args[1].equals("to-device");
      Catalog.loopbackAllowance = () -> new BeamStore(state).loopbackNow(0);
      Catalog.hostAllowance = () -> new HostAllow(new Beam(state).hosts());  // run and to-device check saved options again
      try {
        System.exit(BeamStore.command(root, state, s.launcher, args[1], List.of(args).subList(2, args.length)));
      } catch (BeamStore.IncompleteSavedScan e) {
        System.err.println("[beam] " + e.getMessage());
        System.exit(1);
      }
    }
    for (int i = 0; i < args.length; i++) {
      String a = args[i];
      String v = i + 1 < args.length ? args[i + 1] : null;
      switch (a) {
        case "--port" -> {
          s.port = Integer.parseInt(need(a, v));
          s.portGiven = true;
        }
        // Flags without a value: past the step over a value after the switch, to the next argument.
        case "--beam" -> {
          s.beam = true;
          Catalog.agent = true;
          continue;
        }
        case "--allow-beam" -> {
          s.allowBeam = true;
          continue;
        }
        case "--offer-install" -> {
          s.offerInstall = true;
          continue;
        }
        case "--launchd" -> {
          s.launchd = true;
          continue;
        }
        case "--agent-idle" -> s.agentIdleSeconds = Math.max(5, Integer.parseInt(need(a, v)));
        case "--beam-port" -> s.beamPort = Integer.parseInt(need(a, v));
        case "--keep-days" -> {
          s.keepDays = BeamStore.days(need(a, v), false);
          if (s.keepDays == null) usage("--keep-days takes a number of days (0: as soon as the session has ended)");
        }
        case "--save-sessions" -> {
          s.saveSessions = BeamStore.onOff(need(a, v));
          if (s.saveSessions == null) usage("--save-sessions takes on or off");
        }
        case "--keep-saved-days" -> {
          s.keepSavedDays = BeamStore.days(need(a, v), true);
          if (s.keepSavedDays == null) usage("--keep-saved-days takes a number of days or never");
        }
        case "--bind" -> s.bind = need(a, v);
        case "--token" -> s.token = Files.readAllLines(Path.of(need(a, v))).stream().findFirst().orElse("").strip();
        case "--max" -> {
          s.max = Integer.parseInt(need(a, v));
          s.maxGiven = true;
        }
        case "--idle" -> s.idleSeconds = Integer.parseInt(need(a, v));
        case "--rejoin-grace" -> s.rejoinGraceSeconds = Math.max(0, Math.min(MAX_REJOIN_GRACE, Integer.parseInt(need(a, v))));
        case "--apps" -> s.apps.add(need(a, v));
        case "--engine" -> {
          if (!need(a, v).matches("apksim|art")) usage("--engine takes apksim or art");
          s.artEngine = v.equals("art");
        }
        case "--max-upload" -> s.maxUploadMb = Long.parseLong(need(a, v));
        case "--max-push" -> s.maxPushMb = Math.max(1, Math.min(32, Long.parseLong(need(a, v))));
        case "--allow-rec" -> {
          s.allowRec = true;
          continue;  // no value: the next argument is an option of its own
        }
        case "--allow-logcat" -> {
          s.allowLogcat = true;
          continue;  // no value
        }
        case "--allow-share" -> {
          s.allowShare = true;
          continue;  // no value
        }
        case "--max-viewers" -> s.maxViewers = Math.max(1, Math.min(10_000, Integer.parseInt(need(a, v))));
        case "--no-shell" -> {
          s.noShell = true;
          continue;  // no value
        }
        case "--inspect-network" -> {
          if ("optional".equals(v)) {
            s.inspectOptional = true;  // the value is taken
          } else {
            s.inspectNetwork = true;
            continue;  // no value
          }
        }
        case "--inspect-forward-allow" -> {
          try {
            s.inspectForwardAllow.add(need(a, v));
          } catch (IllegalArgumentException e) {
            System.err.println("[serve] " + e.getMessage());
            System.exit(2);
          }
        }
        // Issue 429: where an app's `--network-host` (catalog line, URL add) may point a host; none unless listed.
        case "--network-host-allow" -> {
          try {
            s.networkHostAllow.add(need(a, v));
          } catch (IllegalArgumentException e) {
            System.err.println("[serve] " + e.getMessage());
            System.exit(2);
          }
        }
        case "--inspect-max-rules" -> {
          String n = need(a, v);
          if (!n.matches("[0-9]{1,3}") || Integer.parseInt(n) < 1 || Integer.parseInt(n) > dev.apksim.net.Inspector.MAX_RULES_LIMIT) {
            throw new IllegalArgumentException("--inspect-max-rules is 1 to " + dev.apksim.net.Inspector.MAX_RULES_LIMIT);
          }
          s.inspectMaxRules = Integer.parseInt(n);
        }
        case "--issue-url" -> s.issueUrl = checkIssueUrl(need(a, v));
        case "--keep-max" -> s.keepMax = Math.max(0, Math.min(100_000, Integer.parseInt(need(a, v))));
        case "--in-flight" -> s.inFlightMax = Math.max(1, Math.min(32, Integer.parseInt(need(a, v))));
        case "--quality" -> s.quality = Integer.parseInt(need(a, v));
        case "--bitrate" -> {
          s.bitrateKbps = Math.max(100, Math.min(100_000, Integer.parseInt(need(a, v))));
          s.bitrateGiven = true;
        }
        case "--codec" -> {
          String c = need(a, v);
          if (!c.equals("auto") && !c.equals("vp9") && !c.equals("h264") && !c.equals("jpeg")) {
            System.err.println("--codec takes auto, vp9, h264 or jpeg\n" + USAGE);
            System.exit(2);
          }
          s.codecMode = c;
        }
        case "--device-size" -> {
          String d = need(a, v);
          int eq = d.indexOf('=');
          String name = eq < 0 ? "" : d.substring(0, eq), size = eq < 0 ? "" : d.substring(eq + 1);
          if (!name.matches("[a-z][a-z0-9-]{0,23}") || Session.DEVICES.contains(name) || s.deviceSizes.containsKey(name)
              || Catalog.deviceSize(size) == null) {
            System.err.println("--device-size takes NAME=WxH[@density] such as hd720=1280x720@1.5 (a new lower-case name; 160-4096 dp a side,"
                + " density 0.75-4, at most 4096 pixels a side)\n" + USAGE);
            System.exit(2);
          }
          s.deviceSizes.put(name, size);
        }
        case "--skins" -> {
          // More folders of skins (docs/skins.md, docs/serve.md "Skins"), searched after the skin store (docs/skins.md "Where skins are") and APKSIM_SKINS.
          Path d = Path.of(need(a, v));
          if (!Files.isDirectory(d)) {
            System.err.println("--skins: no folder " + d + "\n" + USAGE);
            System.exit(2);
          }
          dev.apksim.skin.Skins.addDirs(List.of(d));
        }
        case "--launch-timeout" -> s.launchTimeoutSeconds = Integer.parseInt(need(a, v));
        case "--trust-proxy" -> {
          s.trustProxy = true;
          i--;
        }
        case "--public-origin" -> {
          String o = origin(need(a, v));  // as a browser sends it, as for --allow-origin
          if (o == null) {
            System.err.println("--public-origin takes an origin such as https://app.example.com (no path)\n" + USAGE);
            System.exit(2);
          }
          s.publicOrigin = o;
        }
        case "--base-path" -> {
          String b = need(a, v).replaceFirst("/+$", "");
          // No "." or ".." segments (a browser resolves them, so the prefix it asks for would not be this one), and not
          // serve's own routes: behind a proxy that strips the prefix, /api/apps or /ws would be taken for prefixed.
          if (!b.isEmpty() && (!b.matches("(/[A-Za-z0-9._~-]+)+") || b.matches(".*/\\.{1,2}(/.*)?")
              || b.equals("/ws") || b.equals("/api") || b.startsWith("/api/"))) {
            System.err.println("--base-path takes a path such as /sim (no . or .. segments, not /ws or /api...)\n" + USAGE);
            System.exit(2);
          }
          s.basePath = b;
        }
        case "--allow-origin" -> {
          String o = origin(need(a, v));
          if (o == null) {
            System.err.println("--allow-origin takes an origin such as https://dashboard.example.com (no path)\n" + USAGE);
            System.exit(2);
          }
          s.allowedOrigins.add(o);
        }
        case "--warm" -> {
          s.warm = need(a, v);
          if (!List.of("auto", "on", "off").contains(s.warm)) {
            System.err.println("--warm takes auto, on or off\n" + USAGE);
            System.exit(2);
          }
        }
        case "--warm-standby" -> {
          String n = need(a, v);
          if (!n.equals("0") && !n.equals("1")) {
            System.err.println("--warm-standby takes 0 or 1 (one standby per apksim folder)\n" + USAGE);
            System.exit(2);
          }
          s.warmStandby = Integer.parseInt(n);
        }
        case "--core-dumps" -> {
          s.coreDumps = true;
          i--;
        }
        case "--move-shared-data" -> {
          s.moveSharedData = true;
          i--;
        }
        case "--no-network" -> {
          s.noNetwork = true;
          i--;
        }
        case "-h", "--help" -> {
          System.out.println(USAGE);
          return;
        }
        default -> {
          System.err.println("unknown option " + a + "\n" + USAGE);
          System.exit(2);
        }
      }
      i++;
    }
    if (s.offerInstall && !s.allowBeam && !s.beam) {  // `apksim beam` refuses it with the options it takes (run)
      System.err.println("apksim serve: --offer-install needs --allow-beam (the page moves the session to the visitor's Mac with it)");
      System.exit(2);
    }
    s.run();
  }

  /**
   * An origin as a browser sends it in `Origin`, or null when it is not one: lower case, no default port
   * (`https://a.example:443` is sent as `https://a.example`), an IPv6 address in its short form (RFC 5952:
   * `[0:0:0:0:0:0:0:1]` is sent as `[::1]`). Headers are compared with it as they come.
   */
  static String origin(String given) {
    java.net.URI u;
    try {
      u = new java.net.URI(given.strip().replaceFirst("/$", ""));
    } catch (java.net.URISyntaxException e) {
      return null;
    }
    String scheme = u.getScheme() == null ? "" : u.getScheme().toLowerCase(Locale.ROOT);
    if (!scheme.equals("http") && !scheme.equals("https") || u.getHost() == null || u.getRawUserInfo() != null
        || !(u.getRawPath() == null || u.getRawPath().isEmpty()) || u.getRawQuery() != null || u.getRawFragment() != null) {
      return null;
    }
    String host = u.getHost().toLowerCase(Locale.ROOT);
    if (host.startsWith("[")) {
      try {
        byte[] b = InetAddress.getByName(host.substring(1, host.length() - 1)).getAddress();
        if (b.length != 16) return null;
        host = "[" + ipv6(b) + "]";
      } catch (java.io.IOException e) {
        return null;
      }
    } else if (!host.matches("[a-z0-9.-]+")) {
      return null;
    }
    int port = u.getPort();
    boolean usual = port == -1 || scheme.equals("http") && port == 80 || scheme.equals("https") && port == 443;
    return scheme + "://" + host + (usual ? "" : ":" + port);
  }

  /** RFC 5952's form: hex groups without leading zeros, the longest run of two or more zero groups as "::". */
  private static String ipv6(byte[] b) {
    int[] g = new int[8];
    for (int i = 0; i < 8; i++) g[i] = ((b[2 * i] & 0xff) << 8) | (b[2 * i + 1] & 0xff);
    int best = -1, bestLen = 0;
    for (int i = 0; i < 8; ) {
      if (g[i] != 0) {
        i++;
        continue;
      }
      int j = i;
      while (j < 8 && g[j] == 0) j++;
      if (j - i > bestLen && j - i >= 2) {
        best = i;
        bestLen = j - i;
      }
      i = j;
    }
    StringBuilder s = new StringBuilder();
    for (int i = 0; i < 8; i++) {
      if (i == best) {
        s.append("::");
        i += bestLen - 1;
        continue;
      }
      if (s.length() > 0 && s.charAt(s.length() - 1) != ':') s.append(':');
      s.append(Integer.toHexString(g[i]));
    }
    return s.toString();
  }

  private static void usage(String why) {
    System.err.println(why + "\n" + USAGE);
    System.exit(2);
  }

  private static String need(String option, String value) {
    if (value == null) {
      System.err.println(option + " needs a value\n" + USAGE);
      System.exit(2);
    }
    return value;
  }

  private void run() throws Exception {
    if (beam) {
      // Only what a page on this Mac's own browser needs: loopback, no token (the page's origin is the check), no
      // catalog, proxy or framing of its own.
      if (!bind.equals("127.0.0.1") || token != null || !apps.isEmpty() || trustProxy || publicOrigin != null
          || !basePath.isEmpty() || !allowedOrigins.isEmpty() || allowBeam || offerInstall) {
        System.err.println("apksim beam: takes only --engine, --port, --max, --idle, --rejoin-grace, --quality, --bitrate, --codec, --in-flight,"
            + " --max-upload, --no-network, --launch-timeout, --keep-days, --save-sessions, --keep-saved-days, --launchd, --agent-idle (it listens"
            + " on 127.0.0.1 and asks before a site runs an app)");
        System.exit(2);
      }
      if (!System.getProperty("os.name", "").toLowerCase(Locale.ROOT).contains("mac")) {
        System.err.println("apksim beam: runs only on macOS for now: a site's app runs in macOS's sandbox (docs/beam.md),"
            + " and there is none on this system yet");
        System.exit(2);
      }
      if (artEngine) {
        if (!Files.isReadable(root.resolve("work/art.jar")) || !Files.isReadable(root.resolve("art/jvm.options")))
          usage("beam --engine art needs the ART engine (scripts/build-art.sh)");
        if (Boolean.TRUE.equals(saveSessions) || launchd || warmStandby == 1 || warm.equals("on") || inspectNetwork || inspectOptional || moveSharedData)
          usage("beam --engine art runs fresh, offline sessions only, without launchd, warm-up, native libraries or network inspection");
        noNetwork = true;
        warmStandby = 0;
        saveSessions = false;
        System.err.println("[beam] ART: trusted apps from local pages only, headless, offline, no saved data or native code");
      }
      home = "beam";
      if (!portGiven) port = Beam.DEFAULT_PORT;
      if (!maxGiven) max = BeamStore.DEFAULT_MAX;  // the config's `max` replaces it once the store is read (issue 569)
      if (!bitrateGiven) bitrateKbps = BEAM_KBPS;
      agent = new Beam(state);
      versionSwitch = newVersionSwitch();
      Catalog.hostAllowance = () -> new HostAllow(agent.hosts());
      store = new BeamStore(state);
      Catalog.checkLoopback = true;
      Catalog.loopbackAllowance = () -> store.loopbackNow(port);
      BeamStore.Config c = store.config;
      store.config = new BeamStore.Config(keepDays != null ? keepDays : c.keepDays(),
          saveSessions != null ? saveSessions : c.saveSessions(), keepSavedDays != null ? keepSavedDays : c.keepSavedDays(), c.rec(), c.inspectNetwork(), c.allowAdb(), c.forwardAllow(), c.allowLoopback(), c.max(), c.devices(), c.devicesInspect(), c.switchVersion());
      if (!maxGiven) max = store.config.maxSessions();
      if (!store.lockAgent(port)) {
        int other = store.agentPort();
        System.err.println("apksim beam: an agent already runs for " + state + (other > 0 ? " (port " + other + ")" : "")
            + "; stop it first (two would delete each other's builds)");
        System.exit(2);
      }
    } else if (saveSessions != null || keepSavedDays != null) {
      usage("--save-sessions and --keep-saved-days are apksim beam's");
    } else if (keepDays != null && keepDays <= 0) {
      usage("--keep-days takes a number of days above 0 (how long a kept session's data stays unused)");
    }
    if (beam && keepMax > 0) usage("--keep-max is apksim serve's (the agent keeps sessions with --save-sessions)");
    logs = state.resolve(home + "/logs");
    InetAddress addr = InetAddress.getByName(bind);
    loopbackBind = addr.isLoopbackAddress();
    if (!loopbackBind && (token == null || token.isEmpty())) {
      System.err.println("apksim serve: binding to " + bind + " needs --token FILE (a shared secret every request must carry)");
      System.exit(2);
    }
    if (trustProxy && (token == null || token.isEmpty())) {
      // Any loopback connection counts as the proxy: without a token, a DNS-rebinding page reaching loopback could
      // send its own X-Forwarded-Host and pass as one.
      System.err.println("apksim serve: --trust-proxy needs --token FILE (any loopback connection is taken for the proxy)");
      System.exit(2);
    }
    if (token != null && token.length() < 16) {
      System.err.println("apksim serve: the token must be at least 16 characters");
      System.exit(2);
    }
    if (!Files.isExecutable(launcher)) throw new IOException("no launcher at " + launcher);
    if (!beam) Catalog.hostAllowance = () -> networkHostAllow;
    catalog = new Catalog(apps, state, home, maxUploadMb << 20);
    try (InputStream in = Serve.class.getResourceAsStream("serve.html")) {
      if (in == null) throw new IOException("serve.html is missing from apksim.jar");
      page = withReport(new String(in.readAllBytes(), StandardCharsets.UTF_8)).getBytes(StandardCharsets.UTF_8);
    }
    try (InputStream in = Serve.class.getResourceAsStream("compare.html")) {
      if (in == null) throw new IOException("compare.html is missing from apksim.jar");
      comparePage = in.readAllBytes();
    }
    Files.createDirectories(logs);
    Crash.sweepRecordings(logs, 7);
    Crash.sweep(logs, 7);  // core files and crash reports an earlier run left, and old logs
    warmer = new Warmer(this);
    if (!artBeam()) catalog.onReady = warmer::enqueue;  // no translated class cache on ART
    if (!beam) {
      kept = new KeptStore(state.resolve(home + "/kept"), token, keepMax, keepDays != null ? keepDays : 14);
    }
    ServerSocket server;
    if (launchd) {
      // launchd listens and hands the socket over on stdin (inetdCompatibility with Wait): what the plist names.
      if (!beam || !(System.inheritedChannel() instanceof java.nio.channels.ServerSocketChannel ch)) {
        System.err.println("apksim beam --launchd: no listening socket on stdin (apksim beam install sets that up)");
        System.exit(2);
        return;
      }
      server = ch.socket();
    } else {
      server = new ServerSocket();
      server.setReuseAddress(true);
      server.bind(new InetSocketAddress(addr, port), 64);
    }
    String host = loopbackBind ? (addr instanceof java.net.Inet6Address ? "[::1]" : "localhost") : bind;
    String at = publicOrigin != null ? publicOrigin + basePath : "http://" + host + ":" + server.getLocalPort() + basePath;
    if (!beam) System.err.printf("[serve] %s/%s  (%d apps listed, up to %d sessions, idle %d s, uploads up to %d MB)%n",
        at, token == null ? "" : "?token=...", catalog.listed().size(), max, idleSeconds, maxUploadMb);
    if (trustProxy) System.err.println("[serve] trusting X-Forwarded-Host/-Proto from loopback proxies");
    if (!allowedOrigins.isEmpty()) System.err.println("[serve] pages on " + String.join(", ", allowedOrigins) + " may embed it");
    if (allowBeam) System.err.println("[serve] the page offers Run on this Mac (an apksim beam agent on port " + beamPort + ")"
        + (offerInstall ? ", and how to install apksim to a Mac visitor without it" : ""));
    if (beam) System.err.printf("[beam] agent on 127.0.0.1:%d (protocol %d), up to %d sessions; sites allowed: %s%n", server.getLocalPort(),
        Beam.PROTOCOL, max, agent.trust().entrySet().stream().filter(e -> e.getValue().equals("always")).map(Map.Entry::getKey).toList());
    if (beam) System.err.println("[beam] keeps: " + store.config.describe() + "; " + store.saved().size() + " saved sessions");
    // Kept sessions (issue 221): only once the port is ours, and only by the one server that holds the store, so a
    // second server on this state folder (a busy port, or --keep-max 0) deletes nothing.
    if (kept != null && keepMax > 0) {
      if (kept.claim()) kept.sweep();
      else System.err.println("[serve] another server keeps sessions in " + state + ": this one keeps none");
    }
    // Every server's own leftovers (kept or restored data a stopped server unpacked), whoever owns the kept store: a
    // slot is dropped only unlocked and an hour old, so another server's session in flight is left alone.
    if (kept != null) dropUnusedSeeds();
    warmStandby();
    boolean mac = System.getProperty("os.name", "").toLowerCase(Locale.ROOT).contains("mac");
    if (warm.equals("on") || warm.equals("auto") && !mac) warmer.enqueueAll(catalog.listed());
    else catalog.onReady = null;
    ScheduledExecutorService timer = Executors.newSingleThreadScheduledExecutor(r -> {
      Thread t = new Thread(r, "serve-timer");
      t.setDaemon(true);
      return t;
    });
    timer.scheduleWithFixedDelay(() -> sessions.values().forEach(Session::tick), 2, 2, TimeUnit.SECONDS);
    // Issue 707: a device whose proxy setting a session's inspector left set (its bridge was killed, the device was
    // unplugged) gets it back as soon as adb has the device again; at once when the agent starts.
    // On a thread of its own: it waits for adb, and the timer's other work (sessions' idle limits, pings) must not.
    if (beam) {
      ScheduledExecutorService proxies = Executors.newSingleThreadScheduledExecutor(r -> {
        Thread t = new Thread(r, "serve-device-proxy");
        t.setDaemon(true);
        return t;
      });
      proxies.scheduleWithFixedDelay(() -> {
        try {
          DeviceProxyGuard.recover(deviceProxyDir());
        } catch (RuntimeException e) {
          System.err.println("[beam] device proxy recovery: " + e);  // and again in 5 s: a task that throws is not run again
        }
      }, 0, 5, TimeUnit.SECONDS);
    }
    timer.scheduleWithFixedDelay(() -> {
      if (beam) sweepBeam();
      else {
        catalog.sweep(24 * 3_600_000L, name -> warmer.holdsFile(name) || sessions.values().stream()
            .anyMatch(x -> {
              // Session.app has no path while a URL add downloads: the file the session launched is launchApk.
              java.nio.file.Path f = x.launchApk != null ? x.launchApk : x.app.path();
              return f != null && name.equals(f.getFileName().toString());
            }));
        kept.sweep();  // the owner only (KeptStore.sweep)
        dropUnusedSeeds();
      }
      warmer.prune(catalog.listed().stream().map(Catalog.App::id).collect(java.util.stream.Collectors.toSet()));
    }, 0, 1, TimeUnit.HOURS);
    timer.scheduleWithFixedDelay(() -> {
      Crash.sweep(logs, 7);
      Crash.sweepRecordings(logs, 7);
    }, 1, 1, TimeUnit.HOURS);
    if (beam) timer.scheduleWithFixedDelay(agent::expire, 1, 1, TimeUnit.MINUTES);  // with the moved data of unused grants
    if (allowBeam) {
      // Sessions' data packed for a move (phase 5): gone once their tickets have expired.
      timer.scheduleWithFixedDelay(() -> {
        Path dir = state.resolve("serve/handoff");
        try (var d = Files.newDirectoryStream(dir, "d*.zip")) {
          long cutoff = System.currentTimeMillis() - (tickets.lifetimeSeconds + 60) * 1000L;
          for (Path f : d) if (Files.getLastModifiedTime(f).toMillis() < cutoff) Files.deleteIfExists(f);
        } catch (IOException e) {
          // none yet, or the next round
        }
      }, 1, 1, TimeUnit.MINUTES);
    }
    if (launchd) {
      // Another release installed under this launcher's path (`brew upgrade`): the next page's request would still meet
      // this one. With no session running it ends, and launchd starts the new release at that request (issue 309).
      startedVersion = Beam.version(root);
      timer.scheduleWithFixedDelay(() -> {
        if (sessions.isEmpty() && busy.get() == 0 && !versionSwitch.working() && releaseReplaced()) {
          System.err.printf("[beam] release %s replaced by %s: exiting (launchd starts the new one for the next page)%n",
              startedVersion, Beam.version(root));
          System.exit(0);
        }
      }, 5, 5, TimeUnit.SECONDS);
      // Nothing runs until a page asks: launchd starts the agent again on the next connection.
      // In two steps: first the lock file says "exiting", so `apksim beam status` stops connecting, and requests already
      // on their way are still answered for one more round; then it ends. A connection queued on launchd's socket as
      // the agent ended would have launchd start it again at once (a status poll every second kept it up for good). A
      // page's request meanwhile calls the exit off.
      long[] exitingSince = {0};
      timer.scheduleWithFixedDelay(() -> {
        // Issue 707: not while a device still has a proxy setting to get back (its marker under a day old): launchd
        // starts the agent again only for a page, and the device may be plugged in again long before one asks.
        boolean idle = sessions.isEmpty() && busy.get() == 0 && !versionSwitch.working() && System.currentTimeMillis() - lastActivity > agentIdleSeconds * 1000L
            && !DeviceProxyGuard.waiting(deviceProxyDir(), 24 * 3_600_000L);
        if (!idle) {
          if (exitingSince[0] != 0) store.agentState(Integer.toString(port));
          exitingSince[0] = 0;
        } else if (exitingSince[0] == 0) {
          exitingSince[0] = System.currentTimeMillis();
          store.agentState("exiting");
        } else {
          System.err.printf("[beam] idle for %d s: exiting (launchd starts it again for the next page)%n", agentIdleSeconds);
          System.exit(0);
        }
      }, 5, 5, TimeUnit.SECONDS);
    }
    Runtime.getRuntime().addShutdownHook(new Thread(() -> {
      shuttingDown = true;  // the sessions ending below boot no standby
      if (!beam) stopOwnStandby();
      List<Thread> stopping = new ArrayList<>();
      stopping.add(Thread.ofVirtual().start(warmer::shutdown));  // ends a running warm-up and erases its data slot
      for (Session x : new ArrayList<>(sessions.values())) stopping.add(Thread.ofVirtual().start(() -> x.stop("server stopping")));
      for (Thread t : stopping) {
        try {
          t.join(15_000);
        } catch (InterruptedException e) {
          return;
        }
      }
    }));
    while (true) {
      Socket c = server.accept();
      // A bounded number of connections at once, taken before anything is allocated for one: idle or trickling
      // connections (before any token is checked) cannot use up memory or descriptors.
      if (!connections.tryAcquire()) {
        try {
          c.close();
        } catch (IOException e) {
          // nothing to do
        }
        continue;
      }
      busy.incrementAndGet();
      Thread.ofVirtual().name("serve-http").start(() -> {
        try {
          handle(c);
        } finally {
          // A page's request keeps a launchd agent up; `apksim beam status` asking about it does not (statusRequest).
          if (!statusRequest.get()) lastActivity = System.currentTimeMillis();
          statusRequest.remove();
          busy.decrementAndGet();
          if (!permitFreed.get()) connections.release();
          permitFreed.remove();
        }
      });
    }
  }

  /** The release this launchd agent started from (issue 524); null until the agent is set up, or when not launchd. */
  volatile String startedVersion;

  /**
   * True once the release this launchd agent runs from has been replaced or removed (`brew upgrade` deletes the old
   * cask folder): its launcher is gone or its version line changed. Nothing can be started from it any more (issue 524).
   */
  boolean releaseReplaced() {
    String started = startedVersion;
    return started != null && (!Files.exists(launcher) || !Beam.version(root).equals(started));
  }

  /**
   * Whether sessions' instances use warm-launch standbys: `--warm-standby`, else on unless serve's environment has
   * `APKSIM_STANDBY=0`, on Linux too (the launcher's own default there stays off: serve tells its instances, below).
   */
  boolean standbys() {
    if (warmStandby >= 0) return warmStandby == 1;
    return !"0".equals(System.getenv("APKSIM_STANDBY"));
  }

  /** Set as serve stops (its shutdown hook): a session ending then boots no standby. */
  private volatile boolean shuttingDown;

  static boolean isMac() {
    return System.getProperty("os.name", "").toLowerCase(Locale.ROOT).contains("mac");
  }

  /**
   * A warm-launch standby for the next session, where {@link #standbys} are on: at the start, a second after each
   * session's first frame (Session; serve's instances start none themselves, APKSIM_STANDBY_REFILL=0), and as a
   * session ends. None while the sessions are at `--max` (the launcher starts none if one is there).
   */
  void warmStandby() {
    // One at a time: refills overlap (two tabs closing together, a burst's first frames), and two spawns at once could
    // boot two standbys for one slot (the launcher and Standby also guard against that now).
    synchronized (standbyLock) {
      spawnStandby();
    }
  }

  private final Object standbyLock = new Object();
  /** The slot's socket for serve's standby name (non-beam), and the pid of the standby this serve started there. */
  private String standbySock;
  private volatile long ownStandby = -1;

  private void spawnStandby() {
    if (!standbys() || shuttingDown || artEngine) return;  // the ART engine's launches start their own
    if (releaseReplaced()) return;  // no launcher to start it from; the agent exits once idle
    synchronized (sessions) {
      if (switching) return;  // it would be one of the release being left
      // With every session in use no start could take it: an extra JVM for nothing, in a container's memory most of
      // all. A session's end refills it (ended).
      if (sessions.size() >= max) return;
    }
    // Not into memory already short: the standby would quit once booted, and its boot could push a container over its
    // limit and get a running session's instance killed (as Standby.spawnNext declines for an instance's refill).
    if (dev.apksim.Footprint.memoryShort()) return;
    try {
      // The standby is the JVM sessions' instances become: it gets the no-core policy too (APKSIM_NO_CORE reaches its flags).
      // The agent's instances run in the beam sandbox (b, the launcher's APKSIM_BEAM_SANDBOX), so their standbys too.
      // The variables read once (issue 743): the name's tag and the standby's environment must be the same ones.
      Map<String, String> env = beamEnvNow();
      String name = (noNetwork ? "n" : "") + (coreDumps ? "" : "k") + (beam ? "b" : "") + loopbackFlags(env);
      ProcessBuilder pb = new ProcessBuilder(launcher.toString(), "--spawn-standby", name)
          .redirectErrorStream(true).redirectOutput(ProcessBuilder.Redirect.DISCARD);
      instanceEnvironment(pb, env);
      String before = beam ? null : standbyPid(name);
      pb.start().waitFor(10, TimeUnit.SECONDS);
      if (beam) System.err.println("[beam] standby asked for (name \"" + name + "\"; the launcher starts none if one is there)");
      else noteOwnStandby(name, before);
    } catch (IOException | InterruptedException e) {
      System.err.println("[serve] no standby: " + e);
    }
  }

  /** The pid in the slot's .pid file for this standby name, or null (none, or the slot cannot be named). */
  private String standbyPid(String name) {
    try {
      if (standbySock == null) {
        // The slot as the launcher names it: apksim-client sock KEY FLAGS, KEY the install folder (and the state
        // folder when it is not the install's own work/), as the launcher computes them.
        String root = System.getProperty("apksim.root"), st = System.getProperty("apksim.state");
        if (root == null || st == null) return null;
        String key = st.equals(root + "/work") ? root : root + ":" + st;
        Process p = new ProcessBuilder(root + "/work/runtime/apksim-client", "sock", key, name).redirectErrorStream(true).start();
        String out = new String(p.getInputStream().readAllBytes(), java.nio.charset.StandardCharsets.UTF_8).strip();
        if (!p.waitFor(5, TimeUnit.SECONDS) || p.exitValue() != 0 || out.isEmpty() || out.contains("\n")) return null;
        standbySock = out;
      }
      return Files.readString(Path.of(standbySock + ".pid")).strip();
    } catch (IOException | InterruptedException | RuntimeException e) {
      return null;
    }
  }

  /** After a spawn: the standby this serve just started (a new pid in the slot, its claim written within 2 s). */
  private void noteOwnStandby(String name, String before) throws InterruptedException {
    for (int i = 0; i < 20; i++) {
      String now = standbyPid(name);
      if (now != null && !now.isEmpty()) {
        if (!now.equals(before)) ownStandby = Long.parseLong(now);
        return;
      }
      Thread.sleep(100);
    }
  }

  /**
   * At a clean stop: the standby this serve started, if it still waits for a launch (its claim still in the slot; a
   * standby that took a launch has removed it). Not another serve's in the same folder, nor the agent's (beam: its
   * next start, from launchd, wants it), nor a process that reused the pid (its command line must name the slot:
   * {@code -Dapksim.standby=SOCK}). A waiting standby has no shutdown hook, so its socket and claim are removed here,
   * while the claim still names it.
   */
  private void stopOwnStandby() {
    long pid = ownStandby;  // not under standbyLock: a spawn in progress must not hold up the stop
    String sock = standbySock;
    if (pid <= 0 || sock == null || !claims(sock, pid)) return;
    ProcessHandle h = ProcessHandle.of(pid).orElse(null);
    if (h == null || !h.info().commandLine().map(c -> c.contains("-Dapksim.standby=" + sock)).orElse(false)) return;
    if (!h.destroy()) return;
    try {
      h.onExit().get(2, TimeUnit.SECONDS);
    } catch (Exception e) {
      // Still going: its files stay, and the next spawn finds its pid alive or dead.
      return;
    }
    if (claims(sock, pid)) {
      try {
        Files.deleteIfExists(Path.of(sock));
        Files.deleteIfExists(Path.of(sock + ".pid"));
      } catch (IOException e) {
        // The next spawn removes a dead standby's files.
      }
    }
    System.err.println("[serve] stopped its standby (pid " + pid + ")");
  }

  /** Whether the slot's claim (SOCK.pid) names this pid. */
  private static boolean claims(String sock, long pid) {
    try {
      return Files.readString(Path.of(sock + ".pid")).strip().equals(Long.toString(pid));
    } catch (IOException e) {
      return false;
    }
  }

  private volatile long helloWarmAt;

  /**
   * Issue 577: a page that says hello will probably start a session soon, and the agent may have just started (or idled
   * out): make sure a standby is booting, at most every 5 s (the launcher starts none while one is there).
   */
  void warmStandbyOnHello() {
    long now = System.currentTimeMillis();
    if (!beam) return;
    synchronized (this) {
      if (now - helloWarmAt < 5000) return;
      helloWarmAt = now;
    }
    Thread.ofVirtual().name("beam-standby-hello").start(this::warmStandby);
  }

  /**
   * Issue 428: the opened loopback ports as a beam standby's name carries them (`+3000+8080`, as the launcher names a
   * launch with them), so the standby the agent boots is the one its next launch asks for.
   */
  String loopbackFlags() {
    return loopbackFlags(beamEnvNow());
  }

  /** As {@link #loopbackFlags()}, with the variables read once by the caller (the standby's name and environment agree). */
  String loopbackFlags(Map<String, String> env) {
    if (!beam || store == null) return "";
    StringBuilder sb = new StringBuilder();
    for (int p : store.loopbackNow(port)) sb.append('+').append(p);
    // Issue 743: and the variables its owner set (`apksim beam config env`), which a standby's JVM fixes at its start.
    String tag = BeamEnv.tag(env);
    if (!tag.isEmpty()) sb.append('~').append(tag);
    return sb.toString();
  }

  /** The agent's `apksim beam config env` variables now (issue 743); none for serve. */
  Map<String, String> beamEnvNow() {
    return beam && store != null ? BeamEnv.read(state) : Map.of();
  }

  /** What every instance serve starts (a session's, a cache warm-up's) runs with: no core dumps unless `--core-dumps`. */
  void instanceEnvironment(ProcessBuilder pb) {
    instanceEnvironment(pb, beamEnvNow());
  }

  /** As {@link #instanceEnvironment(ProcessBuilder)}, with the agent's variables read once by the caller. */
  void instanceEnvironment(ProcessBuilder pb, Map<String, String> beamEnv) {
    pb.environment().put("APKSIM_NO_DEFAULTS", "1");  // nor the owner's saved launch options (docs/saved-options.md)
    pb.environment().put("APKSIM_DEVICE_PROFILE", "");  // the owner's default device is not every tab's
    if (coreDumps) pb.environment().remove("APKSIM_NO_CORE");
    else pb.environment().put("APKSIM_NO_CORE", "1");
    // Standbys (issue 561): the launcher uses them on the Mac unless told 0, on Linux only when told 1.
    if (!standbys()) pb.environment().put("APKSIM_STANDBY", "0");
    else if (isMac()) pb.environment().remove("APKSIM_STANDBY");
    else pb.environment().put("APKSIM_STANDBY", "1");
    // The instance that takes a standby does not start the next one itself: serve does, knowing whether a session
    // could still take it (warmStandby). A standby booted from here carries it too, and the launch passes it again.
    if (standbys()) pb.environment().put("APKSIM_STANDBY_REFILL", "0");
    else pb.environment().remove("APKSIM_STANDBY_REFILL");
    // The agent's: an APK a web site sent, in a sandbox of its own (docs/beam.md "The beam sandbox").
    if (beam) {
      pb.environment().put("APKSIM_BEAM_SANDBOX", "1");
      // Issue 428: the loopback ports its owner opened (`apksim beam config allow-loopback`), read now: the launcher puts
      // them in the sandbox profile and in the standby's name, so a change reaches the instances started after it.
      pb.environment().remove("APKSIM_BEAM_LOOPBACK");
      if (store != null && !artBeam()) {
        String ports = store.loopbackNow(port).stream().map(String::valueOf).collect(java.util.stream.Collectors.joining(","));
        if (!ports.isEmpty()) pb.environment().put("APKSIM_BEAM_LOOPBACK", ports);
      }
      // Nothing from the agent's own environment that would skip or weaken the sandbox (the launcher refuses then,
      // but the instance should never get them): it runs outside any sandbox, so none of these describe it.
      for (String k : List.of("APKSIM_SANDBOXED", "APKSIM_NOCACHE", "APKSIM_SANDBOX_TEST")) pb.environment().remove(k);
      // Issue 743: the variables its owner set for every beamed app (`apksim beam config env`), read now like the ports,
      // and their tag, which the launcher puts in the standby's name (a standby keeps the environment it booted with).
      // As one value the launcher adds to the JVM's command only (/usr/bin/env NAME=VALUE ... java): never variables of
      // the launcher's own shell, where a name such as SERVE or SHELLOPTS would change what it does before the sandbox.
      pb.environment().remove("APKSIM_BEAM_ENV");
      pb.environment().remove("APKSIM_BEAM_ENV_TAG");
      if (!beamEnv.isEmpty()) {
        pb.environment().put("APKSIM_BEAM_ENV", BeamEnv.encode(beamEnv));
        pb.environment().put("APKSIM_BEAM_ENV_TAG", BeamEnv.tag(beamEnv));
      }
    } else {
      pb.environment().remove("APKSIM_BEAM_SANDBOX");
      // The skin folders this server searches (--skins too), for an instance started with --skin (issue 246).
      // Absolute: the instance runs in another folder (serve's logs), where a relative one would find nothing.
      List<String> shared = dev.apksim.skin.Skins.sharedDirs().stream().map(p -> p.toAbsolutePath().normalize().toString()).toList();
      if (!shared.isEmpty()) pb.environment().put("APKSIM_SKINS", String.join(":", shared));
      pb.environment().put("APKSIM_SKINS_DIR", dev.apksim.skin.Skins.store().toAbsolutePath().normalize().toString());
    }
  }

  /** The agent's cache for one build (translated classes), kept and deleted with it. */
  Path beamCache(String sha256) {
    return state.resolve("beam/cache").resolve(sha256);
  }

  /**
   * Issue 578: the caches of earlier builds of the same app a beamed build's instance may read (never write) for the
   * translated classes it has in common with them: another build of this package, from this site, signed by the same
   * key (the checks that also let saved data move to a newer build), newest first, at most {@link #SIBLINGS}. The
   * build's identity is recorded in its cache folder (`identity`, written here, which an instance cannot write), so
   * a later build of the app finds it. Empty when the site, package or signers are not known (an unsigned build is
   * its own kind: nothing is shared).
   */
  List<Path> beamSiblings(String build, String site, Path apk) {
    if (build == null || site == null || site.isEmpty() || apk == null) return List.of();
    // Issue 583: a build that already has its own translated classes (and its identity) needs no sibling's, and
    // reading its signers means reading the whole APK, ~1.5 s of every start of a build run before.
    if (hasOwnClasses(beamCache(build))) return List.of();
    String id;
    try {
      List<String> certs = ApkSigners.of(apk).certs();
      if (certs.isEmpty()) return List.of();
      id = "apksim-build-identity 1\n" + dev.apksim.ApkCache.manifestPackage(apk) + "\n" + site + "\n" + String.join(",", certs) + "\n";
    } catch (IOException | RuntimeException e) {
      return List.of();
    }
    try {
      Path mine = beamCache(build);
      Files.createDirectories(mine);
      Path f = mine.resolve("identity");
      if (Files.isRegularFile(f, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
        // Another site ran these same bytes first: the folder is that site's, and it shares nothing with this one.
        if (!id.equals(Files.readString(f))) return List.of();
      } else {
        Path tmp = mine.resolve("identity.tmp-" + Long.toHexString(System.nanoTime()));
        Files.writeString(tmp, id);
        Files.move(tmp, f, java.nio.file.StandardCopyOption.REPLACE_EXISTING, java.nio.file.StandardCopyOption.ATOMIC_MOVE);
      }
      record Cand(Path dir, long time) {}
      List<Cand> found = new ArrayList<>();
      try (var d = Files.newDirectoryStream(state.resolve("beam/cache"))) {
        for (Path p : d) {
          String n = p.getFileName().toString();
          if (n.equals(build) || !n.matches("[0-9a-f]{64}")) continue;
          Path other = p.resolve("identity");
          Path classes = p.resolve("classes");
          if (!Files.isRegularFile(other, java.nio.file.LinkOption.NOFOLLOW_LINKS) || !Files.isDirectory(classes, java.nio.file.LinkOption.NOFOLLOW_LINKS)) continue;
          if (!id.equals(Files.readString(other))) continue;
          found.add(new Cand(p, Files.getLastModifiedTime(classes).toMillis()));
        }
      }
      found.sort((a, b) -> Long.compare(b.time(), a.time()));
      List<Path> out = new ArrayList<>();
      for (Cand c : found) {
        if (out.size() >= SIBLINGS) break;
        out.add(c.dir());
      }
      return out;
    } catch (IOException | RuntimeException e) {
      return List.of();
    }
  }

  /** Whether a build's cache holds its identity and at least one saved pack of translated classes. */
  private static boolean hasOwnClasses(Path dir) {
    try {
      if (!Files.isRegularFile(dir.resolve("identity"), java.nio.file.LinkOption.NOFOLLOW_LINKS)) return false;
      Path classes = dir.resolve("classes");
      if (!Files.isDirectory(classes, java.nio.file.LinkOption.NOFOLLOW_LINKS)) return false;
      try (var w = Files.walk(classes, 3)) {
        return w.anyMatch(f -> f.getFileName().toString().endsWith(".pack"));
      }
    } catch (IOException | RuntimeException e) {
      return false;
    }
  }

  /** How many earlier builds' caches a beamed instance reads from ({@link #beamSiblings}). */
  static final int SIBLINGS = 3;

  /** `-Dapksim.beamSiblingCaches=...` for a beamed launch of this build, or nothing. */
  List<String> beamSiblingArgs(String build, String site, Path apk) {
    List<Path> s = beamSiblings(build, site, apk);
    if (s.isEmpty()) return List.of();
    return List.of("--jvm", "-Dapksim.beamSiblingCaches=" + s.stream().map(Path::toString).collect(java.util.stream.Collectors.joining(java.io.File.pathSeparator)));
  }

  /** Issue 187: what a download needs once its session has ended, until its recordings age out (a week). */
  private final Map<String, Object[]> keptRecs = new ConcurrentHashMap<>();

  void ended(Session s) {
    sessions.remove(s.id);
    // Room again for a session: the standby the sessions at --max went without (warmStandby; none if one is there).
    if (standbys() && !shuttingDown) Thread.ofVirtual().name("serve-standby-refill").start(this::warmStandby);
    Session.Kept k = s.kept();
    if (k != null) {
      long now = System.currentTimeMillis();
      keptRecs.values().removeIf(v -> (long) v[1] < now);
      keptRecs.put(s.id, new Object[] {k, now + 7 * 24 * 3_600_000L});
      // On disk too: an agent that exits when idle must still answer a later download (reloaded by keptOf).
      try {
        Files.createDirectories(k.dir());
        java.util.Properties pr = new java.util.Properties();
        pr.setProperty("key", k.key() == null ? "" : k.key());
        pr.setProperty("site", k.site() == null ? "" : k.site());
        pr.setProperty("rids", String.join(",", k.rids()));
        pr.setProperty("expires", Long.toString(now + 7 * 24 * 3_600_000L));
        try (java.io.OutputStream o = Files.newOutputStream(k.dir().resolve("meta.properties"))) {
          pr.store(o, null);
        }
      } catch (IOException e) {
        System.err.println("[serve] could not keep the recordings' access: " + e);
      }
    }
    if (beam) {
      // Its build's hold starts now (a saved session's, or another running session's, keeps it anyway).
      catalog.released(catalog.buildHash(s.app.path()));
      Thread.ofVirtual().name("beam-sweep").start(this::sweepBeam);
    }
  }

  /** The agent's sweep (docs/beam.md): at its start, hourly, and as sessions start and end. */
  void sweepBeam() {
    // Moved data (phase 5) left by an agent that ended between unpacking it and its session: no grant or session owns
    // it, and no instance holds its lock.
    try (var pkgs = Files.newDirectoryStream(state.resolve("cache/data"))) {
      for (Path pkg : pkgs) {
        try (var slots = Files.newDirectoryStream(pkg, "bm*-0")) {
          for (Path slot : slots) {
            String name = slot.getFileName().toString().replaceFirst("-0$", "");
            if (!name.matches("bm[0-9a-f]{12}") || agent.ownsSeed(name) || sessions.values().stream().anyMatch(x -> name.equals(x.seedSlot))
                || locked(slot)) continue;
            SlotPack.dropSeed(state, name, null, System.err::println);
          }
        }
      }
    } catch (IOException | RuntimeException e) {
      // no app data yet, or the next round
    }
    try {
      store.sweep(catalog, sha -> agent.holds(sha) || warmer.holds(sha)
          || sessions.values().stream().anyMatch(x -> sha.equals(catalog.buildHash(x.app.path()))));
    } catch (RuntimeException e) {
      System.err.println("[beam] sweep failed: " + e);
    }
  }

  /** Whether an instance holds this slot's lock now. */
  private static boolean locked(Path slot) {
    Path lock = slot.resolve(".lock");
    if (!Files.isRegularFile(lock, java.nio.file.LinkOption.NOFOLLOW_LINKS)) return false;
    try (java.nio.channels.FileChannel ch = java.nio.channels.FileChannel.open(lock, java.nio.file.StandardOpenOption.WRITE)) {
      java.nio.channels.FileLock l = ch.tryLock();
      if (l == null) return true;
      l.release();
      return false;
    } catch (java.nio.channels.OverlappingFileLockException e) {
      return true;
    } catch (IOException e) {
      return true;  // unknown: left for the next round
    }
  }

  // ---------------------------------------------------------------- HTTP

  private void handle(Socket socket) {
    try (Socket s = socket) {
      s.setTcpNoDelay(true);
      // The request's head within 10 s in all (a byte at a time does not keep it open), then 30 s per read (uploads).
      s.setSoTimeout(10_000);
      InputStream in = new BufferedInputStream(s.getInputStream(), 1 << 14);
      OutputStream out = new BufferedOutputStream(s.getOutputStream(), 1 << 14);
      Http.Request r = Http.read(in, System.nanoTime() + 10_000_000_000L);
      if (r == null) return;
      s.setSoTimeout(30_000);
      try {
        r = underBase(r, out);
      if (r == null) return;
      r = forwarded(r, s);
      route(r, s, in, out);
      } finally {
        Http.CORS_ORIGIN.remove();
      }
    } catch (IOException e) {
      // the client went away
    } catch (RuntimeException e) {
      System.err.println("[serve] request failed: " + e);
    }
  }

  private void route(Http.Request r, Socket s, InputStream in, OutputStream out) throws IOException {
    if (!hostAllowed(r)) {
      Http.text(out, 403, "this server answers only to localhost");
      return;
    }
    if (beam) {
      beamRoute(r, s, in, out);
      return;
    }
    // An --allow-origin page's requests: their responses say it may read them (health included), and its preflights (a
    // JSON POST with a bearer token sends one, without the token) are answered before authentication. The request
    // itself still needs the token.
    String origin = r.header("origin");
    if (origin != null && allowedOrigins.contains(origin.toLowerCase(Locale.ROOT))) {
      Http.CORS_ORIGIN.set(origin);
      if (r.method().equals("OPTIONS")) {
        Http.respond(out, 204, "text/plain", new byte[0], "Access-Control-Allow-Methods: GET, POST, DELETE",
            "Access-Control-Allow-Headers: Authorization, Content-Type, X-Filename", "Access-Control-Max-Age: 600");
        return;
      }
    }
    // Health probes (Kubernetes, load balancers) cannot send a token: "ok" or why not, nothing more.
    if (r.method().equals("GET") && r.path().equals("/api/health")) {
      String why = notReady();
      Http.text(out, why == null ? 200 : 503, why == null ? "ok" : "not ready: " + why);
      return;
    }
    // The one-time link: keep the token as a cookie and take it out of the address bar. An embedded page (embed=1)
    // keeps it instead, in memory, and sends it with its own requests: a cross-site frame gets no SameSite cookie.
    if (r.method().equals("GET") && r.path().equals("/") && r.param("token") != null && !"1".equals(r.param("embed"))) {
      if (!tokenMatches(r.param("token"))) {
        Http.text(out, 401, "wrong token");
        return;
      }
      Map<String, String> rest = new LinkedHashMap<>(r.query());
      rest.remove("token");
      // A query-only reference: the page's own path as the browser addressed it, under a proxy's prefix or
      // --base-path too, with or without its trailing slash ("./" from /sim would go to the proxy's root).
      String to = "?" + Http.query(rest);
      Http.respond(out, 302, "text/plain", new byte[0], "Location: " + to,
          "Set-Cookie: apksim_token=" + r.param("token") + "; HttpOnly; SameSite=Strict; Path=/; Max-Age=2592000");
      return;
    }
    // A visitor's agent downloading the APK of the app its page is starting (docs/beam.md, phase 2): the ticket, which
    // only a page with the token gets, is the authorization, for that one build and five minutes.
    if (allowBeam && (r.method().equals("GET") || r.method().equals("HEAD")) && r.path().equals("/api/beam/apk")) {
      beamDownload(r, r.param("ticket"), out);
      return;
    }
    // A session's data packed for its tab's Mac (phase 5): the ticket that tab got on its own socket, as for the APK.
    if (allowBeam && r.method().equals("GET") && r.path().equals("/api/beam/data")) {
      String[] t = tickets.check(r.param("ticket"));
      Path zip = t != null && t[0].matches("d[0-9a-f]{24}") ? state.resolve("serve/handoff").resolve(t[0] + ".zip") : null;
      if (zip == null || !Files.isRegularFile(zip, java.nio.file.LinkOption.NOFOLLOW_LINKS) || !catalog.sha256(zip).equals(t[1])) {
        Http.text(out, 403, "no such data, or its ticket has expired");
        return;
      }
      Http.file(out, zip, "application/zip");
      return;
    }
    // A share link (--allow-share): the page and the viewer's socket of one running session, by that session's own key
    // and without the server's token, which the link's holder need not have. Nothing else is opened by it.
    boolean joining = r.method().equals("GET") && r.param("join") != null && (r.path().equals("/") || r.path().equals("/ws"));
    if (joining && joinTarget(r) == null) {
      Http.text(out, 403, "no such shared session: it has ended, or the link is not its link");
      return;
    }
    if (!joining && !authorized(r)) {
      Http.text(out, 401, "this server needs its token: open the link with ?token=... once (or send Authorization: Bearer ...)");
      return;
    }
    boolean write = !r.method().equals("GET") || r.path().equals("/ws");
    if (write && !originAllowed(r)) {
      Http.text(out, 403, "cross-origin request refused");
      return;
    }
    if (allowBeam && r.method().equals("GET") && r.path().equals("/api/beam")) {
      int[] pr = Beam.protocols();  // the page's own (it is this build's)
      Http.json(out, 200, "{\"port\":" + beamPort + ",\"apksim\":" + Http.q(Beam.version(root)) + ",\"protocol\":" + pr[1] + ",\"minProtocol\":" + pr[0]
          + ",\"offerInstall\":" + offerInstall + "}");
      return;
    }
    if (allowBeam && r.method().equals("GET") && r.path().matches("/api/apps/[A-Za-z0-9]{1,40}/(beam|apk)")) {
      String[] parts = r.path().split("/");
      beamApp(parts[3], parts[4].equals("apk"), out);
      return;
    }
    if (r.method().equals("GET") && r.path().startsWith("/api/apps/")) {
      appState(r.path().substring("/api/apps/".length()), out);
      return;
    }
    if (r.method().equals("GET") && r.path().startsWith("/api/skins/")) {
      skinImage(r, r.path().substring("/api/skins/".length()), out);
      return;
    }
    if (r.method().equals("GET") && r.path().matches("/api/sessions/[0-9a-f]{12}/log")) {
      sessionLog(r.path().substring("/api/sessions/".length(), "/api/sessions/".length() + 12), out);
      return;
    }
    if (r.path().startsWith("/api/kept/") && (r.method().equals("GET") || r.method().equals("DELETE"))) {
      keptRoute(r, out);
      return;
    }
    java.util.regex.Matcher fm = java.util.regex.Pattern.compile("/api/sessions/([0-9a-f]{12})/(files|recordings/[0-9a-f]{12})").matcher(r.path());
    if (fm.matches()) {
      sessionFile(r, out, sessions.get(fm.group(1)), fm.group(2), fm.group(1));
      return;
    }
    switch (r.method() + " " + r.path()) {
      case "GET /trace" -> {
        if (!allowRec) {
          Http.text(out, 403, "the server does not allow recordings");
          return;
        }
        try (InputStream page = Serve.class.getResourceAsStream("trace-viewer.html")) {
          Http.respond(out, 200, "text/html; charset=utf-8", page.readAllBytes(), "X-Frame-Options: DENY",
              "Content-Security-Policy: frame-ancestors 'none'");
        }
      }
      case "GET /" -> {
        String compare = r.param("compare");
        if (compare != null && !compare.matches("[A-Za-z0-9]{1,40},[A-Za-z0-9]{1,40}")) {
          Http.text(out, 400, "compare: two app ids, /?compare=BASE,NEW");
          return;
        }
        byte[] body = compare != null ? comparePage : page;
        // --allow-beam: the page also asks this Mac's agent (/beam/hello, /beam/start); its WebSocket is under ws: already.
        String agentSrc = allowBeam ? " http://127.0.0.1:" + beamPort : "";
        String csp = "Content-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src blob: data:; connect-src 'self' ws: wss:"
            + agentSrc + "; base-uri 'none'; form-action 'none'; frame-ancestors ";
        // Framed only by the origins named (--allow-origin), and then without X-Frame-Options, which cannot name them.
        if (allowedOrigins.isEmpty()) Http.respond(out, 200, "text/html; charset=utf-8", body, csp + "'none'", "X-Frame-Options: DENY");
        else Http.respond(out, 200, "text/html; charset=utf-8", body, csp + "'self' " + String.join(" ", allowedOrigins));
      }
      case "GET /api/apps" -> {
        StringBuilder b = new StringBuilder("[");
        for (Catalog.App a : catalog.listed()) {
          if (b.length() > 1) b.append(',');
          b.append("{\"id\":").append(Http.q(a.id())).append(",\"name\":").append(Http.q(a.name())).append('}');
        }
        Http.json(out, 200, b.append(']').toString());
      }
      case "GET /api/devices" -> {
        StringBuilder b = new StringBuilder("[");
        for (Map.Entry<String, String> d : deviceSizes.entrySet()) {
          if (b.length() > 1) b.append(',');
          b.append("{\"name\":").append(Http.q(d.getKey())).append(",\"size\":").append(Http.q(d.getValue())).append('}');
        }
        // The stored skins beside them (issue 246): a picker shows "Pixel 9" for its device, and starts with skin=NAME.
        for (dev.apksim.skin.Skin k : skins()) {
          if (b.length() > 1) b.append(',');
          b.append("{\"name\":").append(Http.q(k.device)).append(",\"size\":").append(Http.q(skinSize(k))).append(",\"skin\":")
              .append(Http.q(k.name)).append(",\"title\":").append(Http.q(k.title)).append('}');
        }
        Http.json(out, 200, b.append(']').toString());
      }
      case "GET /api/skins" -> Http.json(out, 200, skinsJson());
      case "GET /api/status" -> Http.json(out, 200, status());
      case "GET /api/share" -> Http.json(out, 200, shareJson());
      case "POST /api/share" -> {
        // The switch for --allow-share while the server runs: whoever has the token may turn it.
        String allow = r.param("allow");
        if (beam || allow == null || !allow.matches("on|off")) {
          Http.text(out, beam ? 404 : 400, beam ? "not found" : "allow=on or allow=off");
          return;
        }
        setShare(allow.equals("on"));
        Http.json(out, 200, shareJson());
      }
      case "POST /api/upload" -> upload(r, out);
      case "POST /api/apps" -> addApp(r, out);
      case "GET /ws" -> {
        String ins = r.param("inspect");
        if (joining) joinSocket(r, s, in, out);
        else if (r.param("rejoin") != null) rejoinSocket(r, s, in, out, sessions.get(r.param("rejoin")));
        else if (!beam && ins != null && ins.matches("[0-9a-f]{12}")) inspectorSocket(r, s, in, out, sessions.get(ins));
        else websocket(r, s, in, out);
      }
      default -> Http.text(out, 404, "not found");
    }
  }

  /**
   * The report button and the network inspector (report.html: their cards and their script) put into the page at its
   * `apksim:report` markers. A page without the markers is served as it is.
   */
  private static String withReport(String html) throws IOException {
    try (InputStream in = Serve.class.getResourceAsStream("report.html")) {
      if (in == null) throw new IOException("report.html is missing from apksim.jar");
      String frag = new String(in.readAllBytes(), StandardCharsets.UTF_8);
      int cut = frag.indexOf("<!--script-->");
      if (cut < 0) throw new IOException("report.html has no <!--script--> marker between its cards and its script");
      String cards = frag.substring(0, cut), script = "<script>" + frag.substring(cut + "<!--script-->".length()) + "</script>";
      return html.replace("<!--apksim:report-->", cards).replace("<!--apksim:report-script-->", script);
    }
  }

  /**
   * An `--issue-url` template: an https address with `{title}` and/or `{body}` where the page puts the report's title and
   * text (URL-encoded), e.g. `https://github.com/OWNER/REPO/issues/new?title={title}&body={body}`. No credentials in it,
   * no other braces.
   */
  static String checkIssueUrl(String t) {
    try {
      java.net.URI u = java.net.URI.create(t.replace("{title}", "T").replace("{body}", "B"));
      boolean ok = "https".equalsIgnoreCase(u.getScheme()) && u.getHost() != null && u.getRawUserInfo() == null
          && (t.contains("{title}") || t.contains("{body}")) && !t.replace("{title}", "").replace("{body}", "").matches("(?s).*[{}].*")
          && t.length() <= 500;
      if (ok) return t;
    } catch (IllegalArgumentException e) {
      // refused below
    }
    System.err.println("[serve] --issue-url takes an https address with {title} and/or {body}, such as "
        + "https://github.com/OWNER/REPO/issues/new?title={title}&body={body}");
    System.exit(2);
    return null;
  }

  private void upload(Http.Request r, OutputStream out) throws IOException {
    long length = r.chunked() ? -1 : r.contentLength();
    if (length < 0 && !r.chunked()) {
      Http.text(out, 411, "send the APK as the request body, with Content-Length or Transfer-Encoding: chunked");
      return;
    }
    if (length > maxUploadMb << 20) {
      Http.text(out, 413, "too large: " + (length >> 20) + " MB (limit " + maxUploadMb + " MB)");
      return;
    }
    try {
      // The page sends the name URL-encoded (a header carries only Latin-1); Catalog keeps a plain-ASCII form of it.
      String name = r.header("x-filename");
      try {
        name = name == null ? null : java.net.URLDecoder.decode(name, StandardCharsets.UTF_8);
      } catch (IllegalArgumentException e) {
        name = null;
      }
      long ttl = ttlParam(r.param("ttl"));
      Catalog.App a = catalog.upload(r.content(), length, name, List.of());
      if (ttl > 0) catalog.expireAt(a.id(), ttl);
      System.err.printf("[serve] upload %s (%d MB)%n", a.name(), Files.size(a.path()) >> 20);
      Http.json(out, 200, "{\"id\":" + Http.q(a.id()) + ",\"name\":" + Http.q(a.name()) + "}");
    } catch (IOException e) {
      Http.text(out, 400, e.getMessage());
    }
  }

  /** A `ttl` (seconds) from a query or a JSON number: 0 for none; anything but a whole number in range is a 400. */
  private static long ttlParam(Object v) throws IOException {
    if (v == null) return 0;
    long n;
    try {
      n = v instanceof Number x ? x.longValue() : Long.parseLong(v.toString().strip());
      if (v instanceof Number x && x.doubleValue() != n) throw new NumberFormatException();
    } catch (NumberFormatException e) {
      throw new IOException("\"ttl\" is a whole number of seconds");
    }
    if (n < Catalog.TTL_MIN_S || n > Catalog.TTL_MAX_S) {
      throw new IOException("\"ttl\" is " + Catalog.TTL_MIN_S + " to " + Catalog.TTL_MAX_S + " seconds");
    }
    return n;
  }

  /**
   * `POST /api/apps` `{"url": "https://...", "name": "...", "headers": {...}, "options": ["--activity", ".Main", ...]}`
   * (`"ttl": SECONDS` too: the id expires then, used or not; `"sha256": HEX`: a build stored already is answered `ready`
   * without a fetch):
   * serve downloads the APK itself and answers its id at once (docs/serve.md).
   */
  private void addApp(Http.Request r, OutputStream out) throws IOException {
    if (r.contentLength() < 0 && !r.chunked()) {
      Http.text(out, 411, "send a JSON body, with Content-Length or Transfer-Encoding: chunked");
      return;
    }
    long length = r.chunked() ? -1 : r.contentLength();
    byte[] raw = r.content().readNBytes((int) Math.min(BODY_MAX + 1, length < 0 ? Long.MAX_VALUE : length));
    if (raw.length > BODY_MAX) {
      Http.text(out, 413, "the request body is limited to " + BODY_MAX / 1024 + " KB");
      return;
    }
    try {
      if (!(Json.parse(new String(raw, StandardCharsets.UTF_8)) instanceof Map<?, ?> body)) throw new IOException("expected a JSON object");
      if (!(body.get("url") instanceof String url)) throw new IOException("\"url\" is required");
      String name = body.get("name") instanceof String n ? n : null;
      Map<String, String> headers = new LinkedHashMap<>();
      if (body.get("headers") instanceof Map<?, ?> h) {
        for (Map.Entry<?, ?> e : h.entrySet()) {
          String k = String.valueOf(e.getKey());
          if (!(e.getValue() instanceof String v) || !k.matches("[A-Za-z0-9-]{1,64}") || v.chars().anyMatch(c -> c < 0x20)) {
            throw new IOException("\"headers\" takes names and string values");
          }
          headers.put(k, v);
        }
      } else if (body.get("headers") != null) {
        throw new IOException("\"headers\" must be an object");
      }
      List<String> given = new ArrayList<>();
      if (body.get("options") instanceof List<?> l) {
        for (Object o : l) {
          if (!(o instanceof String x)) throw new IOException("\"options\" takes strings");
          given.add(x);
        }
      } else if (body.get("options") != null) {
        throw new IOException("\"options\" must be an array, e.g. [\"--activity\", \".MainActivity\"]");
      }
      long ttl = ttlParam(body.get("ttl"));
      String sha = null;
      if (body.get("sha256") instanceof String x) {
        sha = x.strip().toLowerCase(java.util.Locale.ROOT);
        if (!sha.matches("[0-9a-f]{64}")) throw new IOException("\"sha256\" is 64 hex digits");
      } else if (body.get("sha256") != null) {
        throw new IOException("\"sha256\" must be a string");
      }
      Catalog.App a = catalog.addUrl(url, name, headers, Catalog.launchOptions(given), sha);
      if (ttl > 0) catalog.expireAt(a.id(), ttl);
      Http.json(out, 200, "{\"id\":" + Http.q(a.id()) + ",\"name\":" + Http.q(a.name()) + ",\"state\":\""
          + (a.path() != null ? "ready\",\"sha256\":" + Http.q(catalog.buildHash(a.path())) + "}" : "downloading\"}"));
    } catch (Catalog.Busy e) {
      Http.respond(out, 503, "text/plain; charset=utf-8", (e.getMessage() + "\n").getBytes(StandardCharsets.UTF_8), "Retry-After: 30");
    } catch (IOException e) {
      Http.text(out, 400, e.getMessage());
    } catch (RuntimeException | LinkageError e) {
      // Validation must answer, not drop the connection (issue 307: a framework class missing on this JVM).
      System.err.println("[serve] adding an app failed: " + e);
      Http.text(out, 400, "the app's launch options could not be checked");
    }
  }

  private Session.Kept keptOf(String id) {
    Object[] v = keptRecs.get(id);
    if (v != null) return (long) v[1] < System.currentTimeMillis() ? null : (Session.Kept) v[0];
    if (!id.matches("[0-9a-f]{12}")) return null;
    Path dir = logs.resolve("rec-" + id);
    java.util.Properties pr = new java.util.Properties();
    try (java.io.InputStream in = Files.newInputStream(dir.resolve("meta.properties"), java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
      pr.load(in);
      long exp = Long.parseLong(pr.getProperty("expires", "0"));
      if (exp < System.currentTimeMillis()) return null;
      String key = pr.getProperty("key", ""), site = pr.getProperty("site", "");
      Session.Kept k = new Session.Kept(key.isEmpty() ? null : key, site.isEmpty() ? null : site,
          new java.util.HashSet<>(java.util.Arrays.asList(pr.getProperty("rids", "").split(","))), dir);
      keptRecs.put(id, new Object[] {k, exp});
      return k;
    } catch (IOException | RuntimeException e) {
      return null;
    }
  }

  /**
   * Issue 187: `POST /api/sessions/ID/files?path=` (a file into the running app) and `GET /api/sessions/ID/recordings/RID`
   * (a flight recording the tab saved with `rec save`). The same on the beam agent under `/beam/sessions/ID/...`. A session
   * that is not running (or not this caller's) is a 404.
   */
  private void sessionFile(Http.Request r, OutputStream out, Session s, String what, String sid) throws IOException {
    if (what.equals("files")) {
      if (s == null) {
        Http.text(out, 404, "no such session (or it has ended)");
        return;
      }
      if (!r.method().equals("POST")) {
        Http.text(out, 405, "POST the file as the request body");
        return;
      }
      long length = r.chunked() ? -1 : r.contentLength();
      if (length < 0 && !r.chunked()) {
        Http.text(out, 411, "send the file as the request body, with Content-Length or Transfer-Encoding: chunked");
        return;
      }
      try {
        Http.json(out, 200, s.pushFile(r.param("path"), r.content(), length));
      } catch (Session.PushRefused e) {
        Http.text(out, e.status, e.getMessage());
      } catch (IOException e) {
        Http.text(out, 500, e.getMessage());
      }
      return;
    }
    if (!r.method().equals("GET")) {
      Http.text(out, 405, "GET the recording");
      return;
    }
    String rid = what.substring("recordings/".length());
    Path f = recording(s, sid, rid);
    if (f == null) {
      Http.text(out, 404, "no such recording yet (rec save answers with its id; the file appears when it is written)");
      return;
    }
    Http.file(out, f, "application/octet-stream");
  }

  /** The same server-issued ids for downloads and for taking over a recording, including after its tab closes. */
  private Path recording(Session s, String sid, String rid) {
    if (s != null) return s.recording(rid);
    Session.Kept k = keptOf(sid);
    if (k == null || !k.rids().contains(rid)) return null;
    Path f = k.dir().resolve(rid + ".apkrec");
    return Files.isRegularFile(f, java.nio.file.LinkOption.NOFOLLOW_LINKS) ? f : null;
  }

  /**
   * `GET /api/sessions/ID/log` (token required, like everything but health): the tail of a session's log as text,
   * which has the JVM crash report's header in it when the instance crashed. Bounded ({@link Crash#TAIL_BYTES}); the
   * id is the session's random one and the file is looked up by it alone. Kept as long as the log is (a week).
   */
  private void sessionLog(String id, OutputStream out) throws IOException {
    Path f = logs.resolve(id + ".log");
    if (!Files.isRegularFile(f)) {
      Http.text(out, 404, "no such session log (logs are kept for a week)");
      return;
    }
    List<String> lines = Crash.tail(f, Crash.TAIL_LINES, Crash.TAIL_BYTES);
    Http.respond(out, 200, "text/plain; charset=utf-8", (String.join("\n", lines) + "\n").getBytes(StandardCharsets.UTF_8));
  }

  // ---------------------------------------------------------------- skins (issue 246, docs/serve.md "Skins")

  /** This server's skins (the agent's: the visitor's own), every one that reads and whose device resolves. */
  static List<dev.apksim.skin.Skin> skins() {
    List<dev.apksim.skin.Skin> out = new ArrayList<>();
    try {
      for (dev.apksim.skin.Skin k : dev.apksim.skin.Skins.all(null)) {
        try {
          k.spec();
          out.add(k);
        } catch (IOException e) {
          // a device this build cannot resolve: not offered
        }
      }
    } catch (IOException e) {
      // no store
    }
    return out;
  }

  /** The skin of that name this server has, or null. */
  static dev.apksim.skin.Skin skin(String name) {
    if (name == null || !dev.apksim.skin.Skin.NAME.matcher(name).matches()) return null;
    for (dev.apksim.skin.Skin k : skins()) if (k.name.equals(name)) return k;
    return null;
  }

  /**
   * Launch options with `--skin NAME` replaced by that skin's `--device` (unless they name one): for a launch that cannot
   * read the skin store (a beamed instance or warm-up, whose sandbox reads nothing in the home folder) or may not have the
   * skin (a Mac start of a server's app). A skin this server does not have is just dropped.
   */
  static List<String> skinAsDevice(List<String> given) {
    List<String> launch = new ArrayList<>(given);
    int si = launch.lastIndexOf("--skin");
    if (si < 0 || si + 1 >= launch.size()) return launch;
    dev.apksim.skin.Skin k = skin(launch.get(si + 1));
    for (int i = launch.size() - 2; i >= 0; i--) {
      if (launch.get(i).equals("--skin")) {
        launch.remove(i + 1);
        launch.remove(i);
      }
    }
    int di = launch.lastIndexOf("--device");
    String device = di >= 0 && di + 1 < launch.size() ? launch.get(di + 1) : null;
    // The skin's device, unless the options name another (which keeps its own kind). Named or not, the skin's own
    // device gets its kind (a custom-size watch is a watch), which the size alone would not give; an explicit
    // --device-kind stays as it is.
    if (k != null && (device == null || device.equals(k.device))) {
      if (device == null) launch.addAll(List.of("--device", k.device));
      if (k.kind != null && !launch.contains("--device-kind")) launch.addAll(List.of("--device-kind", k.kind));
    }
    return launch;
  }

  /** "411x914@2.625": the skin's device as dp and density. */
  static String skinSize(dev.apksim.skin.Skin k) {
    try {
      dev.apksim.DeviceSpec d = k.spec();
      return d.widthDp() + "x" + d.heightDp() + "@" + (d.density() == (int) d.density() ? String.valueOf((int) d.density()) : String.valueOf(d.density()));
    } catch (IOException e) {
      return k.device;
    }
  }

  /** `GET /api/skins` (`/beam/skins` on the agent): what a page needs to draw each frame around its canvas. */
  static String skinsJson() {
    StringBuilder b = new StringBuilder("[");
    for (dev.apksim.skin.Skin k : skins()) {
      try {
        String j = k.apiJson();
        if (b.length() > 1) b.append(',');
        b.append(j);
      } catch (IOException e) {
        // its frame is missing or not a PNG: not offered
      }
    }
    return b.append(']').toString();
  }

  /**
   * `GET /api/skins/NAME/frame.png` (frame-land.png, mask.png, cover.png): a skin's image, revalidated by an ETag of its contents
   * (a page caches it; a changed skin is fetched again).
   */
  static void skinImage(Http.Request r, String rest, OutputStream out) throws IOException {
    java.util.regex.Matcher m = java.util.regex.Pattern.compile("([a-z0-9-]+)/(frame\\.png|frame-land\\.png|mask\\.png|cover\\.png)").matcher(rest);
    dev.apksim.skin.Skin k = m.matches() ? skin(m.group(1)) : null;
    Path f = k == null ? null : k.image(m.group(2));
    if (f == null) {
      Http.text(out, 404, "no such skin image");
      return;
    }
    byte[] body = Files.readAllBytes(f);
    String etag;
    try {
      etag = "\"" + HexFormat.of().formatHex(java.security.MessageDigest.getInstance("SHA-256").digest(body), 0, 16) + "\"";
    } catch (java.security.NoSuchAlgorithmException e) {
      throw new IOException(e);
    }
    if (etag.equals(r.header("if-none-match"))) {
      Http.respond(out, 304, "image/png", new byte[0], "ETag: " + etag, "Cache-Control: private, no-cache");
      return;
    }
    Http.respond(out, 200, "image/png", body, "ETag: " + etag, "Cache-Control: private, no-cache");
  }

  /** `GET /api/apps/ID`: an uploaded or added app's state (downloading, ready, failed), for a service that added it. */
  private void appState(String id, OutputStream out) throws IOException {
    Catalog.Download d = catalog.download(id);
    if (d != null && catalog.expiresAt(id) > 0 && catalog.expiresAt(id) < System.currentTimeMillis()) d = null;  // past its ttl
    if (d != null) {
      StringBuilder b = new StringBuilder("{\"id\":").append(Http.q(id)).append(",\"name\":").append(Http.q(d.app.name()));
      if (Session.appDevice(d.app) != null) b.append(",\"device\":").append(Http.q(Session.appDevice(d.app)));
      if (!d.done.isDone()) b.append(",\"state\":\"downloading\"");
      else if (d.done.isCompletedExceptionally()) {
        String why;
        try {
          d.done.join();
          why = "";
        } catch (java.util.concurrent.CompletionException e) {
          why = String.valueOf(e.getCause().getMessage());
        }
        b.append(",\"state\":\"failed\",\"error\":").append(Http.q(why));
      } else {
        b.append(",\"state\":\"ready\"");
        String h = catalog.buildHash(d.done.join().path());
        if (h != null) b.append(",\"sha256\":").append(Http.q(h));
      }
      Http.json(out, 200, b.append(",\"received\":").append(d.received()).append(",\"total\":").append(d.total())
          .append(expiry(id)).append(",\"cache\":\"none\"}").toString());
      return;
    }
    Catalog.App a = catalog.find(id);
    if (a == null) {
      Http.text(out, 404, "no such app (an upload is kept for a day after its last use)");
      return;
    }
    String detail = warmer.detail(a);
    Http.json(out, 200, "{\"id\":" + Http.q(a.id()) + ",\"name\":" + Http.q(a.name())
        + (Session.appDevice(a) != null ? ",\"device\":" + Http.q(Session.appDevice(a)) : "")
        // Its own --device rather than its skin's: a page naming the app's skin to the agent names this device with it.
        + (a.launch().contains("--device") ? ",\"deviceGiven\":true" : "")
        + (Session.appSkin(a) != null ? ",\"skin\":" + Http.q(Session.appSkin(a)) : "") + ",\"state\":\"ready\"" + (catalog.buildHash(a.path()) != null ? ",\"sha256\":" + Http.q(catalog.buildHash(a.path())) : "") + ",\"cache\":"
        + Http.q(warmer.state(a)) + (detail.isEmpty() ? "" : ",\"cacheDetail\":" + Http.q(detail)) + expiry(a.id()) + "}");
  }

  /** `,"expiresInS":N` for an app given a `ttl`, else nothing. */
  private String expiry(String id) {
    long at = catalog.expiresAt(id);
    return at > 0 ? ",\"expiresInS\":" + Math.max(0, (at - System.currentTimeMillis()) / 1000) : "";
  }

  /** Why a session could not start now (the launcher, the state folder, disk space), or null when it could. */
  private String notReady() {
    if (!Files.isExecutable(launcher)) return "no launcher at " + launcher;
    Path dir = state.resolve(home);
    // Where sessions write: their logs, uploads and downloads (each made at startup).
    for (Path d : List.of(dir, logs, dir.resolve("uploads"), dir.resolve("downloads"))) {
      if (!Files.isDirectory(d) || !Files.isWritable(d)) return "the state folder " + d + " is not writable";
    }
    try {
      long free = Files.getFileStore(dir).getUsableSpace();
      // An instance's data slot and caches, and an upload of the largest size allowed.
      long need = (512L << 20) + (maxUploadMb << 20);
      if (free < need) return "low disk space: " + (free >> 20) + " MB free in " + dir + ", need " + (need >> 20);
    } catch (IOException e) {
      return "cannot read the disk's free space: " + e.getMessage();
    }
    return null;
  }

  private void websocket(Http.Request r, Socket s, InputStream in, OutputStream out) throws IOException {
    websocket(r, s, in, out, null, null, null);
  }

  /**
   * Issue 221: `GET /api/kept/KEY` (what this token's key kept, per package: build, size, when saved and last used) and
   * `DELETE /api/kept/KEY` (forgets it all; `409` while a session has it). The key is the client's; only its HMAC under
   * this server's token is stored, so another token's key of the same name is another entry.
   */
  private void keptRoute(Http.Request r, OutputStream out) throws IOException {
    String key = r.path().substring("/api/kept/".length());
    if (!KeptStore.validKey(key)) {
      Http.text(out, 400, "a key is 1-128 letters, digits and . _ ~ -, starting with a letter or digit");
      return;
    }
    // Only the server that owns the store (KeptStore.claim) answers: another on the same state folder knows nothing of
    // the owner's sessions, so it could delete a key one of them holds.
    if (!kept.owned()) {
      Http.text(out, 503, "this server keeps no sessions (--keep-max, or another server on this state folder keeps them)");
      return;
    }
    String id = kept.id(key);
    if (r.method().equals("GET")) {
      Http.json(out, 200, kept.describe(id));
      return;
    }
    int n = kept.forget(id);
    if (n < 0) Http.text(out, 409, "a session is using this key: end it first");
    else if (n == 0) Http.text(out, 404, "nothing is kept under this key");
    else Http.json(out, 200, "{\"forgot\":" + n + "}");
  }

  /** Hold the unpacked recording across servers sharing this state folder, including while importing its data. */
  Path createReplayDir(String id) throws IOException {
    String name = "replay-s" + id;
    if (!holdSeed(name)) throw new IOException("could not reserve the replay folder");
    try {
      return Files.createDirectory(logs.resolve(name));
    } catch (IOException | RuntimeException e) {
      releaseSeed(name);
      throw e;
    }
  }

  void dropReplayDir(Path dir) {
    try {
      SlotPack.deleteTree(dir);
    } finally {
      releaseSeed(dir.getFileName().toString());
    }
  }

  /**
   * Serve's seed slots (`cache/data/<package>/ks<hex>-0`: kept or restored data) that no instance holds and no session
   * of this server names, untouched for an hour: left by a server that stopped between unpacking and its session's end.
   * Startup and hourly, on every server sharing the state folder. A session refreshes its slot's time as its instance
   * ends (Session.keepData), so another server's sweep never takes one being packed.
   */
  private void dropUnusedSeeds() {
    // A server killed during a takeover can leave the HAR and checkpoint here. Only the holder can
    // create or remove this directory. A second server starting up must leave a live session alone.
    try (var dirs = Files.newDirectoryStream(logs, "replay-s*")) {
      for (Path dir : dirs) {
        String name = dir.getFileName().toString();
        if (name.matches("replay-s[0-9a-f]{12}") && holdSeed(name)) dropReplayDir(dir);
      }
    } catch (IOException e) {
      System.err.println("[serve] could not sweep replays: " + e);
    }
    try (var pkgs = Files.newDirectoryStream(state.resolve("cache/data"))) {
      for (Path pkg : pkgs) {
        try (var slots = Files.newDirectoryStream(pkg, "ks*-0")) {
          for (Path slot : slots) {
            String name = slot.getFileName().toString().replaceFirst("-0$", "");
            if (!name.matches("ks[0-9a-f]{12}") || sessions.values().stream().anyMatch(x -> name.equals(x.seedSlot)) || locked(slot)) continue;
            if (System.currentTimeMillis() - Files.getLastModifiedTime(slot, java.nio.file.LinkOption.NOFOLLOW_LINKS).toMillis() < 3_600_000L) continue;
            // Only with its hold (a session of any server keeps it from naming the slot until it is packed and erased),
            // and checked again under it.
            synchronized (seedHolds) {
              try (java.nio.channels.FileChannel hold = seedHold(name)) {
                if (hold == null || locked(slot) || !Files.isDirectory(slot, java.nio.file.LinkOption.NOFOLLOW_LINKS)) continue;
                SlotPack.dropSeed(state, name, null, System.err::println);
              }
            }
          }
        }
      }
    } catch (IOException | RuntimeException e) {
      // no app data yet, or the next round
    }
    // Holds whose slot is gone (a session's ends with its slot; one that stopped leaves the file).
    try (var holds = Files.newDirectoryStream(state.resolve(home + "/seeds"), "ks*.lock")) {
      for (Path h : holds) {
        String name = h.getFileName().toString().replaceFirst("\\.lock$", "");
        if (!name.matches("ks[0-9a-f]{12}")) continue;
        synchronized (seedHolds) {
          try (java.nio.channels.FileChannel hold = seedHold(name)) {
            if (hold == null) continue;
            boolean gone;
            try (var pkgs = Files.list(state.resolve("cache/data"))) {
              gone = pkgs.noneMatch(p -> Files.exists(p.resolve(name + "-0"), java.nio.file.LinkOption.NOFOLLOW_LINKS));
            }
            if (gone) Files.deleteIfExists(h);
          }
        }
      }
    } catch (IOException | RuntimeException e) {
      // none yet
    }
  }

  /**
   * Serve's seed slots (`ks`) are held, across every server sharing the state folder, by an exclusive lock on
   * `serve/seeds/<name>.lock` from before the slot is made until its session has packed and erased it: the instance's
   * own lock on the slot ends with the instance, before that. {@link #dropUnusedSeeds} deletes a slot only with its hold.
   */
  private final Map<String, java.nio.channels.FileChannel> seedHolds = new ConcurrentHashMap<>();

  /**
   * The hold on a seed slot's name, or null when another holds it (a session here or on another server). Never opens
   * the file of a name this server holds: closing any channel to a file can release every lock the JVM has on it
   * (POSIX), so a sweep's open and close would drop a running session's hold. Callers hold {@link #seedHolds}.
   */
  private java.nio.channels.FileChannel seedHold(String name) throws IOException {
    if (seedHolds.containsKey(name)) return null;
    Path dir = state.resolve(home + "/seeds");
    Files.createDirectories(dir);
    java.nio.channels.FileChannel ch = java.nio.channels.FileChannel.open(dir.resolve(name + ".lock"),
        java.nio.file.StandardOpenOption.CREATE, java.nio.file.StandardOpenOption.WRITE);
    try {
      if (ch.tryLock() != null) return ch;
    } catch (java.nio.channels.OverlappingFileLockException e) {
      // this process holds it
    }
    ch.close();
    return null;
  }

  /** Takes the hold for a session's seed slot (kept sessions and restores); false when it cannot. */
  boolean holdSeed(String name) {
    synchronized (seedHolds) {
      return holdSeedLocked(name);
    }
  }

  private boolean holdSeedLocked(String name) {
    try {
      java.nio.channels.FileChannel ch = seedHold(name);
      if (ch == null) return false;
      seedHolds.put(name, ch);
      return true;
    } catch (IOException e) {
      return false;
    }
  }

  /** Gives a seed slot's hold back, once its session has packed and erased it (or it was never used). */
  void releaseSeed(String name) {
    if (name == null) return;
    synchronized (seedHolds) {
      releaseSeedLocked(name);
    }
  }

  private void releaseSeedLocked(String name) {
    java.nio.channels.FileChannel ch = seedHolds.get(name);
    if (ch == null) return;
    try {
      // Its slot is gone: the file goes while still held (a sweeper that opened it meanwhile then finds no slot).
      Files.deleteIfExists(state.resolve(home + "/seeds").resolve(name + ".lock"));
    } catch (IOException e) {
      // the sweep removes it
    }
    try {
      ch.close();
    } catch (IOException e) {
      // released with the channel either way
    }
    seedHolds.remove(name);  // only now: a sweep must not open its file while this channel still holds it
  }

  private String shareJson() {
    int shared = 0, watching = 0;
    for (Session x : sessions.values()) {
      if (x.viewers == null || x.ending()) continue;
      shared++;
      watching += x.viewers.count();
    }
    return "{\"allow\":" + allowShare + ",\"maxViewers\":" + maxViewers + ",\"sessions\":" + shared + ",\"viewers\":" + watching + "}";
  }

  /**
   * Turns sharing on or off for the running server and its running sessions. On: each session's tab is told its link's
   * key. Off: each tab is told it has none, everyone watching is told why and dropped, and each session takes a new
   * key, so a link handed out before never works again, sharing turned back on or not.
   */
  private synchronized void setShare(boolean on) {
    if (allowShare == on) return;
    allowShare = on;
    System.err.println("[serve] sharing turned " + (on ? "on" : "off"));
    // Every viewer first: a tab's socket may be stalled, and telling it must not delay dropping the next session's.
    if (!on) for (Session x : sessions.values()) x.shareClosed();
    for (Session x : sessions.values()) Thread.ofVirtual().name("serve-share-told").start(x::shareChanged);
  }

  /** The running session a share link names (`join=ID&key=KEY`), if this server shares sessions and the key is its key. */
  private Session joinTarget(Http.Request r) {
    String id = r.param("join");
    if (!allowShare || beam || id == null || !id.matches("[0-9a-f]{12}")) return null;
    Session x = sessions.get(id);
    return x != null && x.viewers != null && !x.ending() && x.viewers.keyMatches(r.param("key")) ? x : null;
  }

  /** Set on a connection's thread once it has given its place among {@link #connections} back (a viewer's socket). */
  private static final ThreadLocal<Boolean> permitFreed = ThreadLocal.withInitial(() -> false);

  /** A viewer's WebSocket: it watches the session until either ends (Viewers). */
  private void joinSocket(Http.Request r, Socket s, InputStream in, OutputStream out) throws IOException {
    String key = r.header("sec-websocket-key");
    if (key == null || !"websocket".equalsIgnoreCase(r.header("upgrade"))) {
      Http.text(out, 400, "expected a WebSocket upgrade");
      return;
    }
    Session x = joinTarget(r);
    if (x == null) {
      Http.text(out, 403, "no such shared session: it has ended, or the link is not its link");
      return;
    }
    out.write(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: "
        + WebSocket.acceptKey(key) + "\r\n\r\n").getBytes(StandardCharsets.ISO_8859_1));
    out.flush();
    s.setSoTimeout(0);
    // Viewers are bounded per session (--max-viewers), not by the server's connection limit, which is for connections
    // that have shown nothing yet: a session watched by a hundred would otherwise leave no place for a request.
    connections.release();
    permitFreed.set(true);
    x.viewers.run(new WebSocket(s, in, out), r.param("key"), "1".equals(r.param("still")));
  }

  /**
   * `/ws?inspect=SESSION` (issue 497): a second socket for a running session's network inspector alone (Session#inspectorSocket).
   * Authorized as the session's own socket is (the server's token and origin rules; on the agent, in the route, the
   * session's key and its page's origin). Like a viewer's it gives its place among {@link #connections} back once joined.
   */
  private void inspectorSocket(Http.Request r, Socket s, InputStream in, OutputStream out, Session x) throws IOException {
    String key = r.header("sec-websocket-key");
    if (key == null || !"websocket".equalsIgnoreCase(r.header("upgrade"))) {
      Http.text(out, 400, "expected a WebSocket upgrade");
      return;
    }
    if (x == null || x.ending()) {
      Http.text(out, 404, "no such session (or it has ended)");
      return;
    }
    out.write(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: "
        + WebSocket.acceptKey(key) + "\r\n\r\n").getBytes(StandardCharsets.ISO_8859_1));
    out.flush();
    s.setSoTimeout(0);
    connections.release();
    permitFreed.set(true);
    x.inspectorSocket(new WebSocket(s, in, out));
  }

  /** `site`: the agent's session's page origin (beam), else null; `seed`: its moved data's slot (phase 5), else null. */
  private void websocket(Http.Request r, Socket s, InputStream in, OutputStream out, String site, String seed, String beamLabel) throws IOException {
    String key = r.header("sec-websocket-key");
    if (key == null || !"websocket".equalsIgnoreCase(r.header("upgrade"))) {
      Http.text(out, 400, "expected a WebSocket upgrade");
      return;
    }
    if (!beam && r.param("replay") != null && !allowRec) {
      Http.text(out, 403, "the server does not allow recordings");
      return;
    }
    // Issue 221: a kept session's key (`keep=KEY`), and what a start does when another session has it (`keepBusy=fresh`,
    // the default: it runs without the kept data and keeps nothing; `refuse`: 409, before the upgrade).
    String keepKey = beam ? null : r.param("keep");
    if (keepKey != null && keepKey.isEmpty()) keepKey = null;
    if (keepKey != null && !KeptStore.validKey(keepKey)) {
      Http.text(out, 400, "keep: a key is 1-128 letters, digits and . _ ~ -, starting with a letter or digit");
      return;
    }
    boolean refuseBusy = "refuse".equals(r.param("keepBusy"));
    String keepId = keepKey == null || !kept.on() ? null : kept.id(keepKey);
    // Reserved before the upgrade, so two starts on one key cannot both pass: the loser gets 409 (refuse) or runs
    // without the kept data. Released below unless the session took it (it releases it when it ends).
    boolean took = keepId != null && kept.take(keepId);
    // The page's Start again, or a reload, opens the next session while the last one on the key still ends (its tab's
    // close may not even have arrived yet) and packs its data: waited for, 3 s for the close to come, then as long as
    // the key's session is ending (60 s at most), so the next one starts on what it kept rather than without it.
    long waitFrom = System.currentTimeMillis();
    while (keepId != null && !took) {
      long waited = System.currentTimeMillis() - waitFrom;
      if (waited > 60_000 || waited > 3_000 && !keyEnding(keepId)) break;
      try {
        Thread.sleep(200);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        break;
      }
      took = kept.take(keepId);
    }
    // The ending session gives the key back just before it leaves the session list, and counts against --max until
    // then: a restart on a full server (--max 1) would otherwise be told every session is in use.
    while (took && keyEnding(keepId) && System.currentTimeMillis() - waitFrom < 60_000) {
      try {
        Thread.sleep(50);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        break;
      }
    }
    if (keepId != null && !took && refuseBusy) {
      Http.text(out, 409, "a session is using this key");
      return;
    }
    boolean[] handed = {false};
    try {
      upgraded(r, s, in, out, site, seed, beamLabel, key, keepKey, keepId, took, handed);
    } finally {
      if (took && !handed[0]) kept.release(keepId);
    }
  }

  /** Whether the session holding this kept key is ending (it gives the key back once its data is packed). */
  private boolean keyEnding(String keepId) {
    return sessions.values().stream().anyMatch(x -> keepId.equals(x.keepId) && x.ending());
  }

  /** The rest of a session's start, once its key (if any) is reserved; `handed[0]` set once a session holds it. */
  private void upgraded(Http.Request r, Socket s, InputStream in, OutputStream out, String site, String seed, String beamLabel, String key,
      String keepKey, String keepId, boolean took, boolean[] handed) throws IOException {
    out.write(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: "
        + WebSocket.acceptKey(key) + "\r\n\r\n").getBytes(StandardCharsets.ISO_8859_1));
    out.flush();
    s.setSoTimeout(0);
    WebSocket ws = new WebSocket(s, in, out);
    Catalog.App app = catalog.find(r.param("app"));
    if (app == null) {
      if (seed != null) {
        reopened.remove(seed);
        reopenedChanged.remove(seed);
      }
      SlotPack.dropSeed(state, seed, null, System.err::println);  // its moved data has no session to go to
      releaseSeed(seed);
      ws.sendText("e " + Crash.endJson("no-app", "no such app (an upload is kept for a day after its last use)", null));
      ws.sendText("x no such app (an upload is kept for a day after its last use)");
      ws.close("no such app");
      return;
    }
    Session.Takeover takeover = null;
    String replay = r.param("replay");
    if (!beam && replay != null) {
      String until = r.param("until"), network = r.param("replayNetwork");
      if (!replay.matches("[0-9a-f]{12}[.][0-9a-f]{12}") || until == null || !until.matches("[0-9]{1,18}")
          || !("recorded".equals(network) || "live".equals(network) || "handoff".equals(network))
          || keepKey != null || r.param("restore") != null || r.param("open") != null || r.param("orientation") != null) {
        ws.sendText("x invalid recording, time, network or conflicting launch options");
        ws.close("invalid replay");
        return;
      }
      String sid = replay.substring(0, 12);
      Path file = recording(sessions.get(sid), sid, replay.substring(13));
      if (file == null) {
        ws.sendText("x no such recording (it may have expired)");
        ws.close("no recording");
        return;
      }
      takeover = new Session.Takeover(file, Long.parseLong(until), network);
    }
    Map<String, String> options = new LinkedHashMap<>();
    for (String k : List.of("device", "appearance", "locale", "fontscale", "open", "orientation", "permissions", "codec",
        "still", "audiocodec")) {
      String v = r.param(k);
      if (v != null && !v.isEmpty()) options.put(k, v);
    }
    // Issue 532: `audio=stream` asks for the app's sound as `u` messages on this tab's socket (never a viewer's);
    // `audiocodec=opus` (kept above) as `o` messages, Opus packets, where the instance has an encoder.
    if ("stream".equals(r.param("audio"))) options.put("audiostream", "1");
    // Issue 554: `logcat=1` starts the session with the app's Log output in its log, where it may (the tab can say `logcat on` later).
    if ("1".equals(r.param("logcat")) && (beam || allowLogcat)) options.put("logcat", "1");
    else if ("1".equals(r.param("logcat"))) ws.sendText("r refused: logcat (this server does not allow the app's log in the session's log: --allow-logcat): it starts without");
    // Issue 710: an app that restarts its process gets the inspector's rules and logcat state its tab set; `keeprules=0` declines.
    if ("0".equals(r.param("keeprules"))) options.put("keeprules", "0");
    // Issue 371: the network inspector for this session alone, where the server allows it (`--inspect-network optional`).
    // The agent's sessions ask in `/beam/start` instead (the grant's launch), never here.
    // The page's own query carries inspect=1 to the agent too: said only when the start did not get it.
    if ("1".equals(r.param("inspect")) && beam) {
      if (!store.config.inspectNetwork().equals("on") && !app.launch().contains("--network-inspect")) {
        ws.sendText("r inspect: this Mac's agent takes the ask in /beam/start (\"inspect\": true) where its owner allows it, not here: it starts without");
      }
    } else if ("1".equals(r.param("inspect"))) {
      if (inspectOptional || inspectNetwork) options.put("inspect", "1");
      else ws.sendText("r inspect: this server does not allow the network inspector (--inspect-network optional): it starts without");
    } else if ("0".equals(r.param("inspect")) && !beam) {
      options.put("inspect", "0");  // issue 389: --inspect-network is the default, and this session declines it
    }
    // A skin (issue 246): one of this server's (the agent's: the visitor's), never a path; its device unless the page
    // names one. `off` starts without the app's own --skin.
    // The device's kind the page's skin gives (a custom-size watch), for a device this server does not have a skin for.
    String kindParam = r.param("kind");
    if (kindParam != null && kindParam.matches("phone|foldable|tablet|desktop|tv|watch")) options.put("kind", kindParam);
    String skinParam = r.param("skin");
    if ("off".equals(skinParam)) options.put("skin", "off");
    else if (skinParam != null && !skinParam.isEmpty()) {
      dev.apksim.skin.Skin k = skin(skinParam);
      if (k == null) {
        ws.sendText("r skin: no skin named " + skinParam.replaceAll("[^a-z0-9-]", "?") + " here: it starts without one");
        options.put("skin", "off");  // without one: not the app's own either
      } else {
        options.put("skin", k.name);
      }
    }
    // A reopened saved session (issue 181) starts as it was saved (device, appearance, locale, font scale, permissions),
    // as `apksim beam run` does, unless the page names them.
    Map<String, Object> reopenedRec = beam && seed != null && reopened.containsKey(seed) ? store.saved(reopened.get(seed)) : null;
    if (reopenedRec != null) {
      for (String k : List.of("device", "appearance", "locale", "fontscale", "permissions")) {
        // A --device in the start's own options names the device (issue 519): the saved one does not replace it.
        if (k.equals("device") && reopenedNamedDevice.contains(seed) && Session.appDevice(app) != null) continue;
        if (reopenedRec.get(k) instanceof String v && !v.isEmpty()) options.putIfAbsent(k, v);
      }
    }
    // A size a Fill tab gave the session it was saved from (`WxH@D`): within the bounds a beam tab's `device` command has.
    boolean savedSize = reopenedRec != null && options.get("device") != null && options.get("device").equals(reopenedRec.get("device"))
        && Session.checkBeam("device " + options.get("device")) != null;
    // Only a device this server names (built in, --device-size, or the app's own default), never a client's own string;
    // anything else, or none, is the app's default device, else the phone.
    String device = options.get("device");
    if (device != null && !savedSize && !Session.deviceAllowed(this, app, device)) options.remove("device");
    // A reopened saved session (issue 181) runs only while it holds its saved session's lock: without it, it would be a
    // copy nothing puts back (its app's writes erased when it ends). A `dataFrom` copy of the same session reading it
    // holds that lock for a moment (within one JVM even two shared locks on a file collide): waited for, briefly.
    String reopenSid = beam && seed != null ? reopened.get(seed) : null;
    BeamStore.SavedHold reopenLock = reopenSid == null ? null : holdSaved(reopenSid);
    if (reopenSid != null && reopenLock == null) {
      reopened.remove(seed);
      reopenedChanged.remove(seed);
      SlotPack.dropSeed(state, seed, null, System.err::println);
      releaseSeed(seed);
      ws.sendText("e " + Crash.endJson("busy", "saved session " + reopenSid + " is busy on this Mac (being copied for a newer build, or forgotten): start it again", null));
      ws.sendText("x saved session " + reopenSid + " is busy on this Mac (being copied for a newer build, or forgotten): start it again");
      ws.close("busy");
      return;
    }
    Session session;
    synchronized (sessions) {
      // Also when the agent is about to end for another release (issue 768): this start's grant was taken before that.
      if (sessions.size() >= max || switching) {
        String full = switching ? "apksim on this Mac is switching to another version: try again in a moment"
            : "all " + max + " sessions are in use: try again in a minute";
        if (reopenLock != null) reopenLock.close();
        if (seed != null) {
          reopened.remove(seed);
          reopenedChanged.remove(seed);
        }
        SlotPack.dropSeed(state, seed, null, System.err::println);
        releaseSeed(seed);
        ws.sendText("e " + Crash.endJson("busy", full, null));
        ws.sendText("x " + full);
        ws.close("busy");
        return;
      }
      byte[] id = new byte[6];
      RANDOM.nextBytes(id);
      session = new Session(this, HexFormat.of().formatHex(id), app, options, ws);
      if (takeover != null) session.takeOver(takeover);
      session.seedSlot = seed;  // the agent's moved data
      if (keepKey != null) {
        if (keepId == null) session.keptState = "off";
        else if (took) {
          session.keepId = keepId;  // released when the session ends (Session.eraseData)
          handed[0] = true;
        }
        else session.keptState = "busy";
      }
      if (beam) {
        session.site = site;
        session.label = reopenedRec != null ? (reopenedRec.get("label") instanceof String rl ? rl : null) : beamLabel;  // a reopened session keeps its record's own
        session.keep = store.config.saveSessions();
        if (reopenSid != null) {
          // Issue 181: a reopened saved session, held (shared, as `run` holds it) until it ends.
          session.savedId = reopenSid;
          session.savedLock = reopenLock;
          session.savedChanged = reopenedChanged.getOrDefault(seed, -1L);
          session.keep = true;
        }
      }
      sessions.put(session.id, session);
    }
    // Admission has to win first. Resolve the APK and unpack outside the sessions lock, before prepareKept.
    String restore = r.param("restore");
    if (!beam && allowBeam && restore != null && seed == null) {
      try {
        restoreSeed(restore, session, ws);
        ws.sendText("r its data is back on the server: it starts with what it had saved");
      } catch (IOException | RuntimeException e) {
        ws.sendText("r could not restore its data (" + e.getMessage() + "): it starts without it");
      }
    }
    if (beam) agent.settled(catalog.buildHash(app.path()));
    System.err.printf("[serve] session %s: %s on %s%n", session.id, app.name(), session.device);
    if (session.viewers != null) session.viewers.info("\"app\":" + Http.q(app.name()) + ",\"device\":" + Http.q(session.device));
    boolean shareSaid = session.viewers != null && allowShare;
    String keySaid = shareSaid ? session.viewers.key() : null;
    ws.sendText(info(session, keySaid, false, false));
    // Sharing switched while that was put together: what it said of the link may be stale, so say it again.
    if (session.viewers != null && (allowShare != shareSaid || shareSaid && !keySaid.equals(session.viewers.key()))) session.shareChanged();
    session.run();
  }

  /**
   * The `i` message a session's controlling tab gets first: its id and what the page may offer. `shareKey`: the
   * view-only link's key to tell it, or null. Again for a tab that rejoins (issue 529), with `"rejoined":true`, and for
   * one that takes a detached session back, with `"attached":true` too (what a page does for the one holds for both).
   */
  private String info(Session x, String shareKey, boolean rejoined, boolean attached) {
    return "i {\"id\":" + Http.q(x.id) + ",\"app\":" + Http.q(x.app.name()) + (x.deviceSerial() != null ? deviceSizeField(x.deviceSerial()) : ",\"device\":" + Http.q(x.device))
        + ",\"idleLimitS\":" + idleSeconds + ",\"logcat\":" + (beam || allowLogcat) + (artBeam() ? ",\"engine\":\"art\"" : beam && x.deviceSerial() == null ? ",\"keep\":" + x.keep : "")
        // Issue 626: a session on a real device says so, and which.
        + (x.deviceSerial() != null ? ",\"target\":\"device\",\"targetDevice\":" + deviceInfoJson(x.deviceSerial()) : "")
        // What the page may offer: the report (a recording, needs --allow-rec) and the network inspector.
        + (beam ? ",\"rec\":" + (x.recChannels() != null) + (x.recChannels() != null ? ",\"recChannels\":" + Http.q(x.recChannels()) : "")
            : ",\"rec\":" + allowRec + (issueUrl != null ? ",\"issueUrl\":" + Http.q(issueUrl) : ""))
        // Whether this session has the inspector, and whether a session could (a page offers the switch only where it works).
        // What a `shell` message may run here (issue 397): "off", "limited" or "full"; and whether an adb device comes.
        + ",\"maxBroadcasts\":" + dev.apksim.BroadcastSpec.COUNT_MAX + ",\"shell\":" + Http.q(x.shellMode()) + (beam ? ",\"adb\":" + x.wantsAdb() : "")
        + ",\"audio\":" + Http.q(x.audioStreamState()) + ",\"inspect\":" + x.inspecting() + ",\"inspectAllowed\":" + x.inspectAllowed()
        // --allow-share: the key of this session's view-only link (`?join=ID&key=KEY`), for its own tab alone.
        + ((shareKey != null) ? ",\"share\":" + Http.q(shareKey) + ",\"maxViewers\":" + maxViewers : "")
        + (x.inspecting() ? ",\"inspectMaxRules\":" + inspectMaxRules : "")
        // Issue 707: a device session's inspector, once its bridge has said (a rejoining page gets it here).
        + (x.deviceInspectJson() != null ? ",\"inspectDevice\":" + x.deviceInspectJson() : "")
        // Issue 529: how long a hold keeps the session for a reloaded page (0: none), and whether this socket rejoined.
        + ",\"rejoinS\":" + rejoinGraceSeconds + (rejoined ? ",\"rejoined\":true" : "") + (attached ? ",\"attached\":true" : "") + "}";
  }

  /**
   * `/ws?rejoin=ID&hold=TOKEN` (issue 529): the reloaded page takes its held session back, as its controlling tab.
   * Authorized as the session's own socket was (serve: the token and origin rules; the agent: in its route, the
   * session's key and its page's origin), then by the hold's one-time token. Refused before the upgrade (409) when the
   * session is not held or the token is not its token, so a page can fall back to starting a new session.
   */
  private void rejoinSocket(Http.Request r, Socket s, InputStream in, OutputStream out, Session x) throws IOException {
    String key = r.header("sec-websocket-key");
    if (key == null || !"websocket".equalsIgnoreCase(r.header("upgrade"))) {
      Http.text(out, 400, "expected a WebSocket upgrade");
      return;
    }
    if (x == null || x.ending()) {
      Http.text(out, 409, "no held session to rejoin (it has ended, or its hold lapsed)");
      return;
    }
    // Decided and answered under the session's lock: a refusal is an HTTP status, and once the session has the socket
    // anything may write to it (a viewer joining, the inspector), so the upgrade must be out by then.
    WebSocket nw = new WebSocket(s, in, out);
    String why = x.rejoin(nw, r.param("hold"), "1".equals(r.param("still")), () -> {
      out.write(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: "
          + WebSocket.acceptKey(key) + "\r\n\r\n").getBytes(StandardCharsets.ISO_8859_1));
      out.flush();
    }, () -> info(x, x.viewers != null && allowShare ? x.viewers.key() : null, true, false));
    if (why != null) {
      Http.text(out, 409, why);
      return;
    }
    // The sound as the reloaded page takes it: an older page, which asks for no Opus, gets PCM.
    x.audioCodecTab(r.param("audiocodec"));
    s.setSoTimeout(0);
    // The session's first socket still holds a place among the connections (its thread runs the session): this one
    // gives its own back, as a viewer's does.
    connections.release();
    permitFreed.set(true);
    x.greetRejoined(nw);
    x.awaitSocketDone(nw);
  }

  /**
   * `/ws?attach=ID&token=TOKEN` on the agent: a tab takes a detached session back (Session#attach), with the stream it
   * can show (`codec`, `still`, `audio`, `audiocodec`, as at a start). The route has checked the grant, which names the
   * session. 409 before the upgrade when another tab has it by now, or it has ended.
   */
  private void attachSocket(Http.Request r, Socket s, InputStream in, OutputStream out, Session x) throws IOException {
    String key = r.header("sec-websocket-key");
    if (key == null || !"websocket".equalsIgnoreCase(r.header("upgrade"))) {
      Http.text(out, 400, "expected a WebSocket upgrade");
      return;
    }
    if (x == null || x.ending()) {
      Http.text(out, 409, "the session has ended");
      return;
    }
    Map<String, String> asked = new LinkedHashMap<>();
    for (String k : List.of("codec", "still")) {
      String v = r.param(k);
      if (v != null && !v.isEmpty()) asked.put(k, v);
    }
    if ("stream".equals(r.param("audio"))) asked.put("audiostream", "1");
    WebSocket nw = new WebSocket(s, in, out);
    String why = x.attach(nw, asked, () -> {
      out.write(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: "
          + WebSocket.acceptKey(key) + "\r\n\r\n").getBytes(StandardCharsets.ISO_8859_1));
      out.flush();
    }, () -> info(x, null, true, true));
    if (why != null) {
      Http.text(out, 409, why);
      return;
    }
    x.audioCodecTab(r.param("audiocodec"));
    s.setSoTimeout(0);
    connections.release();  // the session's first connection still holds its place, as for a rejoin
    permitFreed.set(true);
    x.greetRejoined(nw);
    x.openAttached();
    x.awaitSocketDone(nw);
  }

  // ---------------------------------------------------------------- beam (docs/beam.md)

  /**
   * `--allow-beam`: what the page tells this Mac's agent about an app (`GET /api/apps/ID/beam`: name, size, SHA-256,
   * launch options), and the APK itself (`/apk`), which the page passes on when the agent does not have it. Only for
   * an app this token holder could open a session on anyway.
   */
  private void beamApp(String id, boolean bytes, OutputStream out) throws IOException {
    Catalog.App a = catalog.find(id);
    if (a == null) {
      Http.text(out, 404, "no such app (an upload is kept for a day after its last use)");
      return;
    }
    if (catalog.downloading(a)) {
      Http.text(out, 409, "this app is still downloading to the server: try again when it is ready");
      return;
    }
    Path apk;
    try {
      apk = catalog.file(a, what -> {}, () -> false);
    } catch (IOException e) {
      Http.text(out, 409, e.getMessage());
      return;
    }
    if (bytes) {
      Http.file(out, apk, "application/vnd.android.package-archive");
      return;
    }
    // The app's options as the Mac's agent takes them. A --skin is this server's: the Mac may not have it, so it goes as
    // the skin's device (unless the app names one); the page draws the server's frame either way (issue 246).
    List<String> launch = skinAsDevice(a.launch());
    StringBuilder opts = new StringBuilder("[");
    for (int i = 0; i < launch.size(); i++) {
      String o = launch.get(i);
      if (o.equals("--engine")) { i++; continue; }  // the server's choice never travels to an agent
      opts.append(opts.length() > 1 ? "," : "").append(Http.q(o));
    }
    String sha = catalog.sha256(apk);
    Http.json(out, 200, "{\"id\":" + Http.q(a.id()) + ",\"name\":" + Http.q(a.name()) + ",\"size\":" + Files.size(apk)
        + ",\"sha256\":" + Http.q(sha) + ",\"options\":" + opts.append(']') + ",\"ticket\":" + Http.q(tickets.mint(a.id(), sha))
        + ",\"ticketSeconds\":" + tickets.lifetimeSeconds + "}");
  }

  /** `GET`/`HEAD /api/beam/apk?ticket=T`: the APK a valid ticket names, while that app's file is still that build. */
  private void beamDownload(Http.Request r, String ticket, OutputStream out) throws IOException {
    String[] t = tickets.check(ticket);
    Catalog.App a = t == null ? null : catalog.find(t[0]);
    if (a == null || catalog.downloading(a)) {
      Http.text(out, 403, "no such ticket, or it has expired (each lasts " + tickets.lifetimeSeconds / 60 + " minutes): start again");
      return;
    }
    Path apk;
    try {
      apk = catalog.file(a, what -> {}, () -> false);
    } catch (IOException e) {
      Http.text(out, 409, e.getMessage());
      return;
    }
    if (!catalog.sha256(apk).equals(t[1])) {
      Http.text(out, 409, "this app's file has changed since the ticket was made: start again");
      return;
    }
    boolean head = r.method().equals("HEAD");
    if (!head && r.header("range") == null) {
      System.err.printf("[serve] beam: %s downloaded by a visitor's agent%n", a.name());
    }
    Http.file(out, apk, "application/vnd.android.package-archive", head, r.header("range"),
        "X-Checksum-Sha256: " + t[1]);
  }

  /**
   * The saved session's lock (`saved/<id>.lock`) held shared on a channel of its own, for a reopened session's life;
   * tried for up to 10 s (a copy for a newer build holds it while it reads the slot, `forget` exclusively). Null when it
   * cannot be had, or the saved session is gone.
   */
  private BeamStore.SavedHold holdSaved(String id) {
    long until = System.currentTimeMillis() + 10_000;
    while (true) {
      try {
        BeamStore.SavedHold h = store.hold(id, false);
        if (h != null) {
          // Checked again once held: `forget` (which holds it exclusively) may have erased it just before.
          if (store.saved(id) != null) return h;
          h.close();
          return null;
        }
      } catch (IOException e) {
        // try again
      }
      if (System.currentTimeMillis() > until) return null;
      try {
        Thread.sleep(100);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        return null;
      }
    }
  }

  /** A start's answer for saved data: which saved session it reopened (`saved`) or copied (`dataFrom`). */
  private static String localAnswer(String local) {
    if (local == null) return "";
    String id = local.substring(local.indexOf(' ') + 1);
    return local.startsWith("@saved ") ? ",\"saved\":" + Http.q(id) : ",\"dataFrom\":" + Http.q(id);
  }

  /**
   * `DELETE /beam/saved` (all of this site's saved sessions) and `DELETE /beam/saved/ID` (one): issue 382. Only the
   * asking origin's own, as `GET /beam/saved` lists; the Mac's owner is asked first unless the site is trusted. A
   * session a tab has open is skipped. Answers `{"erased":[ids],"skipped":[{"id","why"}]}`.
   */
  private void deleteSaved(String o, String id, OutputStream out) throws IOException {
    if ("never".equals(agent.trust().get(o))) {
      Http.text(out, 403, "this Mac does not let " + o + " use it (apksim beam trust)");
      return;
    }
    List<Map<String, Object>> mine = store.savedFrom(o);
    if (id != null) mine.removeIf(rec -> !id.equals(String.valueOf(rec.get("id"))));
    if (id != null && mine.isEmpty()) {
      Http.text(out, 404, "no saved session " + id + " from " + o + " on this Mac (GET /beam/saved lists them)");
      return;
    }
    if (mine.isEmpty()) {
      Http.json(out, 200, "{\"erased\":[],\"skipped\":[]}");
      return;
    }
    if (!agent.allowedToDelete(o, mine.size())) {
      Http.text(out, 403, "this Mac's owner did not allow deleting " + (mine.size() == 1 ? "it" : "them"));
      return;
    }
    java.util.Set<String> ids = new java.util.HashSet<>();
    for (Map<String, Object> rec : mine) ids.add(String.valueOf(rec.get("id")));
    BeamStore.Forgotten f = store.forgetAll(rec -> ids.contains(String.valueOf(rec.get("id"))) && o.equals(rec.get("site")), catalog);
    StringBuilder b = new StringBuilder("{\"erased\":[");
    for (int k = 0; k < f.erased().size(); k++) b.append(k > 0 ? "," : "").append(Http.q(String.valueOf(f.erased().get(k).get("id"))));
    b.append("],\"skipped\":[");
    for (int k = 0; k < f.skipped().size(); k++) {
      String[] sk = f.skipped().get(k);
      // The page gets a fixed reason: an exception's text may name a path on this Mac.
      String why = sk[2].startsWith("it is open") ? "it is open: quit it first" : "could not be erased";
      if (!sk[2].startsWith("it is open")) System.err.println("[beam] saved session " + sk[0] + " not erased: " + sk[2]);
      b.append(k > 0 ? "," : "").append("{\"id\":").append(Http.q(sk[0])).append(",\"why\":").append(Http.q(why)).append('}');
    }
    Http.json(out, 200, b.append("]}").toString());
  }

  /** Whether a saved session is open in a tab now (its copy held by a grant or a running session). */
  boolean savedOpen(String id) {
    reopenedNamedDevice.retainAll(reopened.keySet());
    for (var e : List.copyOf(reopened.entrySet())) {
      String seed = e.getKey();
      boolean live = agent.ownsSeed(seed) || sessions.values().stream().anyMatch(x -> seed.equals(x.seedSlot));
      if (!live && reopened.remove(seed, e.getValue())) reopenedChanged.remove(seed);  // its grant expired or its session ended
      else if (e.getValue().equals(id)) return true;
    }
    return false;
  }

  /**
   * Issue 181: a saved session's data copied into a slot of the session's own (`bm<hex>-0`), as a moved session's is:
   * packed from the saved slot (`k<id>-0` and its `.device`, through folder handles, links left out) and unpacked by
   * {@link #seedFrom}, which checks it is the build's package. `@saved ID` reopens it (the copy goes back over the saved
   * slot when the session ends: {@link Session}); `@from ID` starts a build on a copy, which leaves the saved session as
   * it was, and only when the build is the same package signed by the same key as the saved one, as Android requires of
   * an update that keeps an app's data. The slot's name, or throws why not.
   */
  private String savedSeed(String origin, String local, Path apk) throws IOException {
    if (!local.startsWith("@saved ")) return copySaved(origin, local, apk);
    synchronized (reopened) {  // two tabs reopening one saved session at once: one gets it
      String id = local.substring(local.indexOf(' ') + 1);
      if (savedOpen(id)) throw new IOException("saved session " + id + " is open in another tab on this Mac: close it first");
      return copySaved(origin, local, apk);
    }
  }

  private String copySaved(String origin, String local, Path apk) throws IOException {
    boolean reopen = local.startsWith("@saved ");
    String id = local.substring(local.indexOf(' ') + 1);
    Map<String, Object> rec = store.saved(id);
    if (rec == null || !origin.equals(rec.get("site"))) throw new IOException("saved session " + id + " is gone");
    String pkg = String.valueOf(rec.get("package"));
    if (!pkg.matches("[A-Za-z0-9._]{1,255}")) throw new IOException("saved session " + id + " names no app");
    if (!reopen) {
      // Not while a tab has it open (an upload grant made before that tab's start reaches here only now): the copy would
      // be of data about to change, and its read would hold the lock that tab's session takes.
      if (savedOpen(id)) throw new IOException("saved session " + id + " is open in another tab on this Mac: close it first");
      String own = dev.apksim.ApkCache.manifestPackage(apk);
      if (!pkg.equals(own)) {
        throw new IOException("this build is " + own + ", saved session " + id + " is " + pkg + "'s data: an app starts only on its own");
      }
      List<String> saved = new ArrayList<>();
      if (rec.get("signers") instanceof List<?> l) for (Object x : l) saved.add(String.valueOf(x));
      String savedSha = rec.get("sha256") instanceof String h ? h : "";
      if (saved.isEmpty() && catalog.hasBuild(savedSha)) saved = ApkSigners.of(catalog.buildFile(savedSha)).certs();
      if (saved.isEmpty()) throw new IOException("saved session " + id + " does not say who signed its build, and that build is gone");
      ApkSigners.Signers now;
      try {
        now = ApkSigners.of(apk);
      } catch (IOException e) {
        throw new IOException("this build's signer cannot be read (" + e.getMessage() + ")");
      }
      if (!now.certs().equals(saved)) {
        throw new IOException("this build is signed by another key than saved session " + id + "'s (an update keeps the app's data"
            + " only when the same key signs it: debug builds made on different machines have different debug keys)");
      }
    }
    Path slot = state.resolve("cache/data").resolve(pkg).resolve("k" + id + "-0");
    if (!Files.isDirectory(slot, java.nio.file.LinkOption.NOFOLLOW_LINKS)) throw new IOException("saved session " + id + " has no data on this Mac");
    Path dir = state.resolve("beam/import");
    Files.createDirectories(dir);
    Path zip = dir.resolve("saved-" + Long.toHexString(System.nanoTime()) + ".zip");
    // Held while it is read: forget and a write-back wait (the session's hold), and a `run` opening it meanwhile takes
    // another slot instead of writing this one (its slot's lock). One copy of a saved session at a time here: a second
    // channel on the slot's lock, closed, would release the first's (POSIX).
    try (BeamStore.SavedHold shared = store.hold(id, false)) {
      if (shared == null) throw new IOException("it is busy (being forgotten, or a tab's session is being put back into it): try again");
      synchronized (store.copyMonitor(id)) {
        return copyHeld(origin, id, rec, slot, pkg, apk, zip, reopen);
      }
    } catch (IOException | RuntimeException e) {
      throw new IOException("saved session " + id + "'s data could not be copied: " + e.getMessage());
    } finally {
      Files.deleteIfExists(zip);
    }
  }

  private String copyHeld(String origin, String id, Map<String, Object> rec, Path slot, String pkg, Path apk, Path zip, boolean reopen)
      throws IOException {
    // Checked again now that it is held: `forget` may have erased it since it was read.
    if (store.saved(id) == null || !Files.isDirectory(slot, java.nio.file.LinkOption.NOFOLLOW_LINKS)) throw new IOException("it is gone");
    try (java.nio.channels.FileChannel ch = java.nio.channels.FileChannel.open(slot.resolve(".lock"), java.nio.file.StandardOpenOption.CREATE,
        java.nio.file.StandardOpenOption.WRITE)) {
      java.nio.channels.FileLock own;
      try {
        own = ch.tryLock();
      } catch (java.nio.channels.OverlappingFileLockException e) {
        own = null;
      }
      if (own == null) throw new IOException("it is open on this Mac (apksim beam run): quit it first");
      try (OutputStream f = new java.io.BufferedOutputStream(Files.newOutputStream(zip, java.nio.file.StandardOpenOption.CREATE_NEW))) {
        SlotPack.pack(state, slot, pkg, f);
      }
      long changedAt = BeamStore.changed(store.saved(id));  // under the slot's lock: no run is writing it now
      String name = seedFrom(zip, apk, agent.importing::add, agent.importing::remove);
      if (reopen) {
        reopenedChanged.put(name, changedAt);
        reopened.put(name, id);
      }
      store.used(id);
      System.err.printf("[beam] %s: saved session %s's data (%d KB) %s into %s%n", origin, id, Files.size(zip) >> 10,
          reopen ? "reopened" : "copied for a newer build", name);
      return name;
    }
  }

  /**
   * Phase 5: a moved session's data (SlotPack) from the page's server, with its ticket, unpacked into a slot of its own
   * (`cache/data/<pkg>/bm<hex>-0` and its .device), which the session's instance then runs in without --fresh. The
   * slot's name, or throws why not. `spec` is "TICKET URL".
   */
  private String beamSeed(String origin, String spec, Path apk) throws IOException {
    String[] v = spec.split(" ", 2);
    if (v.length != 2) throw new IOException("bad data address");
    java.net.URI u = pageAddress(origin, v[1], "/api/beam/data");
    java.net.http.HttpClient client = java.net.http.HttpClient.newBuilder()
        .followRedirects(java.net.http.HttpClient.Redirect.NEVER).connectTimeout(java.time.Duration.ofSeconds(10)).build();
    java.net.http.HttpRequest req = java.net.http.HttpRequest.newBuilder(u.resolve(u.getRawPath() + "?ticket="
            + java.net.URLEncoder.encode(v[0], StandardCharsets.UTF_8))).timeout(java.time.Duration.ofMinutes(10)).GET().build();
    Path dir = state.resolve("beam/import");
    Files.createDirectories(dir);
    Path zip = dir.resolve("data-" + Long.toHexString(System.nanoTime()) + ".zip");
    try {
      java.net.http.HttpResponse<Path> resp;
      try {
        resp = client.send(req, java.net.http.HttpResponse.BodyHandlers.ofFile(zip));
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        throw new IOException("interrupted");
      }
      if (resp.statusCode() != 200) throw new IOException("the server answered " + resp.statusCode() + " for the data");
      if (Files.size(zip) > SlotPack.MAX_BYTES) throw new IOException("the data is too large");
      return seedPack(origin, zip, apk, "");
    } finally {
      Files.deleteIfExists(zip);
    }
  }

  /**
   * Phase 5 behind a sign-in (issue 173): the pack the agent could not download, sent by the tab, which fetched it with
   * its own credentials (`POST /beam/upload-data`). Taken as a download is: at most {@link SlotPack#MAX_BYTES}, then
   * every check of {@link #seedFrom}. The slot's name, or throws why not.
   */
  private String seedUpload(String origin, InputStream body, long length, Path apk) throws IOException {
    if (length > SlotPack.MAX_BYTES) throw new IOException("the data is too large");
    Path dir = state.resolve("beam/import");
    Files.createDirectories(dir);
    Path zip = dir.resolve("data-" + Long.toHexString(System.nanoTime()) + ".zip");
    try {
      try (java.io.OutputStream f = Files.newOutputStream(zip, java.nio.file.StandardOpenOption.CREATE_NEW)) {
        // Only the request's own body (a known length is not read past: the connection's next bytes are not its).
        byte[] buf = new byte[64 * 1024];
        long total = 0;
        while (length < 0 || total < length) {
          int n = body.read(buf, 0, (int) (length < 0 ? buf.length : Math.min(buf.length, length - total)));
          if (n < 0) break;
          total += n;
          if (total > SlotPack.MAX_BYTES) throw new IOException("the data is too large");
          f.write(buf, 0, n);
        }
        if (length >= 0 && total < length) throw new IOException("the data ended early");
      }
      return seedPack(origin, zip, apk, " (sent by the tab)");
    } finally {
      Files.deleteIfExists(zip);
    }
  }

  /** A moved session's pack, downloaded or sent, into a slot of its own; the slot's name. */
  private String seedPack(String origin, Path zip, Path apk, String how) throws IOException {
    // Until its grant owns it (the caller makes it next), the sweep leaves it.
    String name = seedFrom(zip, apk, agent.importing::add, agent.importing::remove);
    System.err.printf("[beam] %s: a moved session's data (%d KB) into %s%s%n", origin, Files.size(zip) >> 10, name, how);
    return name;
  }

  /**
   * Phase 5's answer when the agent could not download the session's data (issue 173): to a page in protocol 2 or
   * later, `need: "data"` with a grant for the tab to send the pack (`dataUpload`) and why (`dataWhy`); to an older
   * page, which would read that as a session grant, the 502 it always got. `via`: how the build came, if it did.
   */
  private void dataNeeded(OutputStream out, String o, int protocol, Catalog.App a, String sha, List<String> launch, String via,
      String label, IOException e) throws IOException {
    if (protocol < 2) {
      Http.text(out, 502, "the session's data did not reach this Mac: " + e.getMessage());
      return;
    }
    System.err.println("[beam] could not download " + a.name() + "'s moved data from " + o + ": " + e.getMessage() + " (the tab is asked)");
    Http.json(out, 200, "{\"need\":\"data\",\"dataUpload\":" + Http.q(agent.grant(Beam.Kind.DATA, o, a.id(), sha, a.name(), launch, null, protocol, label))
        + (via == null ? "" : ",\"via\":" + Http.q(via)) + ",\"dataWhy\":" + Http.q(e.getMessage()) + "}");
  }

  /**
   * A hand-off pack unpacked into a fresh slot (`cache/data/<package>/bm<12 hex>-0`) for a session of `apk`: on the
   * agent (a moved session), or on the server (a move the Mac could not take, restored). Only the build's own package
   * (from its manifest), only into a plain app folder. `claim` and `unclaim` are told the slot's name around the
   * unpack (the agent's sweep must leave it meanwhile). The slot's name, or throws why not.
   */
  String seedFrom(Path zip, Path apk, java.util.function.Consumer<String> claim, java.util.function.Consumer<String> unclaim)
      throws IOException {
    return seedFrom(zip, apk, "bm", claim, unclaim);
  }

  /**
   * As above, into a slot named `<prefix><12 hex>`: `bm` for moved and restored data (the agent's sweep knows those),
   * `ks` for serve's kept sessions, which only serve's own sweep looks at (an agent sharing the state folder must not
   * take a kept session's slot for one of its own left behind).
   */
  String seedFrom(Path zip, Path apk, String prefix, java.util.function.Consumer<String> claim, java.util.function.Consumer<String> unclaim)
      throws IOException {
    String pkg = SlotPack.packageOf(zip);
    if (pkg == null) throw new IOException("the data names no app");
    // Only into the build's own app folder: a pack naming another package (the owner's own app, say) would otherwise
    // put a site's files in that app's data folder.
    String own = dev.apksim.ApkCache.manifestPackage(apk);
    if (!pkg.equals(own)) throw new IOException("the data is " + pkg + "'s, not this app's (" + own + ")");
    byte[] rnd = new byte[6];
    RANDOM.nextBytes(rnd);
    String name = prefix + HexFormat.of().formatHex(rnd);
    // Into the app's own folder, never through a link: beamed instances may make an app's folder there (the sandbox
    // lets them make a folder only, but one made before that rule, or by anything else, is checked here).
    Path data = state.resolve("cache/data"), pkgDir = data.resolve(pkg);
    Files.createDirectories(pkgDir);
    if (!Files.isDirectory(data, java.nio.file.LinkOption.NOFOLLOW_LINKS) || !Files.isDirectory(pkgDir, java.nio.file.LinkOption.NOFOLLOW_LINKS)
        || !pkgDir.toRealPath().equals(data.toRealPath().resolve(pkg))) {
      throw new IOException("the app's data folder is not a plain folder: " + pkgDir);
    }
    // Held (ks) only now, past the checks that can throw: from here every failure gives it back.
    if (prefix.equals("ks") && !holdSeed(name)) throw new IOException("its slot is held elsewhere: try again");
    claim.accept(name);
    try {
      SlotPack.unpack(zip, pkgDir.resolve(name + "-0"));
    } catch (IOException | RuntimeException e) {
      unclaim.accept(name);
      releaseSeed(name);
      throw e;
    }
    return name;
  }

  // Tickets belong to this server. Exclude a second restore of the same pack without serializing other sessions.
  private final Set<String> restoring = ConcurrentHashMap.newKeySet();

  /** A failed move back to the server (docs/beam.md phase 5). Only a session taking its seed consumes the pack. */
  private void restoreSeed(String ticket, Session session, WebSocket ws) throws IOException {
    String[] t = tickets.check(ticket);
    if (t == null || !t[0].matches("d[0-9a-f]{24}")) throw new IOException("its ticket has expired");
    Path zip = state.resolve("serve/handoff").resolve(t[0] + ".zip");
    if (!restoring.add(t[0])) throw new IOException("its data is being restored");
    try {
      if (!Files.isRegularFile(zip, java.nio.file.LinkOption.NOFOLLOW_LINKS) || !catalog.sha256(zip).equals(t[1])) {
        throw new IOException("its data is gone (restored already, or expired)");
      }
      // A configured URL has no app.path() even after download. Check the package against the file Session.start uses.
      Path apk = catalog.file(session.app, what -> ws.sendText("p " + what), session::ending);
      String name = seedFrom(zip, apk, "ks", n -> {}, n -> {});
      try {
        synchronized (session) {  // stop() must either see the seed or leave its cleanup to us
          if (session.ending()) throw new IOException("the session ended");
          Files.deleteIfExists(zip);
          session.seedSlot = name;
        }
      } catch (IOException | RuntimeException e) {
        SlotPack.dropSeed(state, name, null, System.err::println);
        releaseSeed(name);
        throw e;
      }
    } finally {
      restoring.remove(t[0]);
    }
  }

  /**
   * The agent's routes (`apksim beam`). Any page may ask `/beam/hello` (it says only whether that page's origin is
   * allowed); `/beam/start` runs the prompt for an origin not yet allowed, and answers a session grant for an APK the
   * agent has by its hash, else an upload grant; `/beam/upload` takes the APK once and checks its hash;
   * `/beam/upload-data` a moved session's data the agent could not download (protocol 2); `/ws` opens the session for
   * its grant only. Every grant is for one origin and one use.
   */
  private void beamRoute(Http.Request r, Socket s, InputStream in, OutputStream out) throws IOException {
    String sent = r.header("origin");
    String o = sent == null ? null : origin(sent);
    // A page's own answers only, so any page may read them (each says nothing beyond what that page may know).
    if (o != null && o.equals(sent)) Http.CORS_ORIGIN.set(o);  // only an origin that is already its validated form
    if (artEngine && o != null && !Set.of("127.0.0.1", "localhost", "[::1]").contains(java.net.URI.create(o).getHost())) {
      Http.text(out, 403, "beam --engine art runs trusted apps from local pages only");
      return;
    }
    if (r.method().equals("OPTIONS")) {
      // The browser's preflight for the JSON start and the upload; and Private Network Access's, for browsers that send it.
      Http.respond(out, 204, "text/plain", new byte[0], "Access-Control-Allow-Methods: GET, POST, DELETE",
          "Access-Control-Allow-Headers: Content-Type, X-Filename", "Access-Control-Allow-Private-Network: true",
          "Access-Control-Max-Age: 600");
      return;
    }
    if (r.method().equals("GET") && r.path().equals("/beam/hello")) {
      if (o != null && agent.trusted(o)) warmStandbyOnHello();  // only a site the owner trusts may cause a JVM to boot
      int[] pr = Beam.protocols();
      if (artEngine) {
        Http.json(out, 200, "{\"apksim\":" + Http.q(Beam.version(root)) + ",\"protocol\":" + pr[1] + ",\"minProtocol\":" + pr[0]
            + ",\"trusted\":" + (o != null && agent.trusted(o)) + ",\"asking\":" + agent.asking(o) + ",\"engine\":\"art\",\"max\":" + max
            + ",\"switchVersion\":false,\"relay\":false,\"inspect\":\"off\",\"adb\":false,\"devices\":\"off\",\"devicesInspect\":\"off\""
            + ",\"attach\":false,\"allowRequest\":[],\"forward\":[],\"loopback\":[],\"hosts\":[],\"maxBroadcasts\":" + dev.apksim.BroadcastSpec.COUNT_MAX
            + ",\"rejoinS\":" + rejoinGraceSeconds + ",\"options\":" + Catalog.optionsJson(ART_BEAM_UNSUPPORTED) + "}");
        return;
      }
      Http.json(out, 200, "{\"apksim\":" + Http.q(Beam.version(root)) + ",\"protocol\":" + pr[1] + ",\"minProtocol\":" + pr[0] + ",\"trusted\":"
          + (o != null && agent.trusted(o)) + ",\"asking\":" + agent.asking(o) + ",\"switchVersion\":" + versionSwitch.offered() + ",\"switchWhen\":" + Http.q(store.readConfig().switchVersion()) + ",\"relay\":true,\"inspect\":" + Http.q(store.config.inspectNetwork()) + ",\"inspectOptOut\":true,\"max\":" + max + ",\"allowRequest\":[\"forward\",\"loopback\",\"host\"],\"forward\":" + (o != null && agent.trusted(o) ? forwardJson() : "[]") + ",\"adb\":" + store.allowAdbNow() + ",\"devices\":" + Http.q(store.devicesNow() ? "on" : "off") + ",\"devicesInspect\":" + Http.q(store.devicesInspectNow() ? "on" : "off") + ",\"loopback\":" + (o != null && agent.trusted(o) ? store.loopbackNow(port) : List.of()) + ",\"hosts\":" + (o != null && agent.trusted(o) ? hostsJson() : "[]") + ",\"maxBroadcasts\":" + dev.apksim.BroadcastSpec.COUNT_MAX + ",\"rejoinS\":" + rejoinGraceSeconds + ",\"attach\":true,\"options\":" + Catalog.optionsJson() + "}");
      return;
    }
    // `apksim beam status` (docs/beam.md, phase 6): to a local tool only, never a page (a browser always sends Origin).
    // `apksim beam stop` (same rule): the agent ends once this answer is out; launchd starts it again for the next page.
    if (sent == null && r.method().equals("POST") && r.path().equals("/beam/stop")) {
      statusRequest.set(true);
      boolean force = "1".equals(r.param("force"));
      if (!sessions.isEmpty() && !force) {
        Http.text(out, 409, sessions.size() + " session(s) running: apksim beam stop --force ends them too");
        return;
      }
      Http.json(out, 200, "{\"stopping\":true,\"sessions\":" + sessions.size() + "}");
      Thread.ofPlatform().daemon().name("apksim-beam-stop").start(() -> {
        try {
          Thread.sleep(300);
        } catch (InterruptedException e) {
          // ends anyway
        }
        System.err.println("[beam] stopped by `apksim beam stop`");
        System.exit(0);
      });
      return;
    }
    if (sent == null && r.method().equals("GET") && r.path().equals("/beam/status")) {
      statusRequest.set(true);
      StringBuilder b = new StringBuilder("{\"port\":" + port + ",\"max\":" + max + ",\"keeps\":" + Http.q(store.config.describe())
          + ",\"sessions\":[");
      for (Session x : sessions.values()) {
        if (b.charAt(b.length() - 1) != '[') b.append(',');
        b.append("{\"id\":").append(Http.q(x.id)).append(",\"app\":").append(Http.q(x.app.name())).append(",\"site\":")
            .append(Http.q(String.valueOf(x.site))).append(",\"device\":").append(Http.q(String.valueOf(x.device)))
            .append(",\"keep\":").append(x.keep).append(",\"detached\":").append(x.detached).append(",\"tab\":").append(!x.attachable()).append(",\"pid\":").append(x.pid).append(",\"idleS\":")
            .append((System.currentTimeMillis() - x.lastInput) / 1000).append('}');
      }
      Http.json(out, 200, b.append("]}").toString());
      return;
    }
    if (o == null) {
      Http.text(out, 403, "the agent runs apps for browser pages only (a request with its page's Origin)");
      return;
    }
    if (artEngine) {
      if (r.method().equals("GET") && r.path().equals("/beam/saved")) {
        Http.json(out, 200, "[]");
        return;
      }
      // No device, agent configuration or saved-session operations on this agent.
      if (!(r.method().equals("POST") && Set.of("/beam/start", "/beam/upload").contains(r.path()))
          && !(r.method().equals("GET") && (r.path().equals("/ws") || r.path().startsWith("/beam/skins")
              || r.path().matches("/beam/sessions/[0-9a-f]{12}/log")))) {
        Http.text(out, 409, "unavailable with beam --engine art");
        return;
      }
    }
    // Issue 418: the tail of a session's log, for the page that started it (its origin and the key its socket sent),
    // while the session runs and after it ended, as long as the log is kept (a week).
    java.util.regex.Matcher lm = java.util.regex.Pattern.compile("/beam/sessions/([0-9a-f]{12})/log").matcher(r.path());
    if (r.method().equals("GET") && lm.matches()) {
      Session x = sessions.get(lm.group(1));
      String fk = x != null ? x.fileKey : null, site = x != null ? x.site : null;
      if (x == null) {
        java.util.Properties pr = new java.util.Properties();
        try (java.io.InputStream acc = Files.newInputStream(logs.resolve(lm.group(1) + ".access"), java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
          pr.load(acc);
          fk = pr.getProperty("key", "");
          site = pr.getProperty("site", "");
        } catch (IOException | RuntimeException e) {
          fk = null;
        }
      }
      String key = r.param("key");
      if (fk == null || fk.isEmpty() || key == null || !java.security.MessageDigest.isEqual(key.getBytes(StandardCharsets.UTF_8),
          fk.getBytes(StandardCharsets.UTF_8)) || !o.equals(site)) {
        Http.text(out, 404, "no such session log (logs are kept for a week)");
        return;
      }
      sessionLog(lm.group(1), out);
      return;
    }
    java.util.regex.Matcher fm = java.util.regex.Pattern.compile("/beam/sessions/([0-9a-f]{12})/(files|recordings/[0-9a-f]{12})").matcher(r.path());
    if (fm.matches()) {
      // Issue 187: this page's own session only: its origin, and the key the session sent that tab on its socket.
      Session x = sessions.get(fm.group(1));
      Session.Kept k = x != null ? x.kept() : keptOf(fm.group(1));
      String fk = x != null ? x.fileKey : k == null ? null : k.key();
      String site = x != null ? x.site : k == null ? null : k.site();
      String key = r.param("key");
      if (fk == null || key == null || !java.security.MessageDigest.isEqual(key.getBytes(StandardCharsets.UTF_8),
          fk.getBytes(StandardCharsets.UTF_8)) || !o.equals(site)) {
        Http.text(out, 404, "no such session (or it has ended)");
        return;
      }
      sessionFile(r, out, x, fm.group(2), fm.group(1));
      return;
    }
    // The visitor's own skins (issue 246): to a site they trust only, as their private frames are their own. The page
    // draws the frame around its canvas; nothing is uploaded anywhere.
    if (r.method().equals("GET") && (r.path().equals("/beam/skins") || r.path().startsWith("/beam/skins/"))) {
      if (!agent.trusted(o)) {
        Http.text(out, 403, "this Mac's skins are for sites it trusts (apksim beam trust allow ORIGIN)");
        return;
      }
      if (r.path().equals("/beam/skins")) Http.json(out, 200, skinsJson());
      else skinImage(r, r.path().substring("/beam/skins/".length()), out);
      return;
    }
    if (r.method().equals("DELETE") && r.path().startsWith("/beam/saved/")) {
      String id = r.path().substring("/beam/saved/".length());
      if (!id.matches("[0-9a-f]{12}")) Http.text(out, 404, "no such saved session");
      else deleteSaved(o, id, out);
      return;
    }
    // Issue 626: this Mac's adb devices, for a trusted site while the owner allows device sessions.
    if (r.method().equals("GET") && r.path().equals("/beam/devices")) {
      String no = deviceRefusal(o);
      if (no != null) {
        Http.text(out, 403, no);
        return;
      }
      List<DeviceTarget.Device> list;
      try {
        list = DeviceTarget.list();
      } catch (IOException e) {
        Http.text(out, 503, e.getMessage());
        return;
      }
      StringBuilder b = new StringBuilder("{\"devices\":[");
      for (DeviceTarget.Device d : list) {
        if (b.charAt(b.length() - 1) != '[') b.append(',');
        b.append(d.json());
        if (d.state().equals("device")) deviceInfo.put(d.serial(), d);
      }
      Http.json(out, 200, b.append("]}").toString());
      return;
    }
    String route = r.method() + " " + r.path();
    boolean starts = route.equals("POST /beam/start") || route.equals("POST /beam/upload") || route.equals("POST /beam/upload-data");
    // (Not /ws: it needs a grant, which a switch waits for (Beam.starting), and it looks at `switching` as it registers.)
    if (starts && !startBegins(out)) return;
    try {
      beamAction(route, r, s, in, out, o);
    } finally {
      if (starts) startEnds();
    }
  }

  /** The agent's routes that only a page's origin may use and that need no key of their own. */
  private void beamAction(String route, Http.Request r, Socket s, InputStream in, OutputStream out, String o) throws IOException {
    switch (route) {
      case "POST /beam/start" -> beamStart(r, o, out);
      case "POST /beam/allow" -> beamAllow(r, o, out);
      // Issue 768: another release, for a site the owner trusts, if the owner confirms this very switch.
      case "POST /beam/version" -> beamVersion(r, o, out);
      case "GET /beam/version" -> {
        if (agent.trusted(o)) Http.json(out, 200, versionSwitch.statusJson());
        else Http.json(out, 403, UNTRUSTED_SWITCH);
      }
      case "GET /beam/saved" -> {
        // Issue 181: what this site may start on (its own saved sessions only), so a page can offer "start signed in".
        StringBuilder b = new StringBuilder("[");
        if (!"never".equals(agent.trust().get(o))) {
          String want = r.param("label");
          if (want != null && want.isEmpty()) want = null;
          for (Map<String, Object> rec : store.savedFrom(o, want)) {
            if (b.length() > 1) b.append(',');
            String sha = rec.get("sha256") instanceof String h ? h : "";
            b.append("{\"id\":").append(Http.q(String.valueOf(rec.get("id")))).append(",\"app\":").append(Http.q(String.valueOf(rec.get("app"))))
                .append(",\"package\":").append(Http.q(String.valueOf(rec.get("package")))).append(",\"sha256\":").append(Http.q(sha))
                .append(",\"build\":").append(catalog.hasBuild(sha)).append(",\"open\":").append(savedOpen(String.valueOf(rec.get("id"))))
                .append(",\"saved\":").append(BeamStore.whole(rec.get("saved"))).append(",\"lastUsed\":").append(BeamStore.whole(rec.get("lastUsed")))
                .append(rec.get("label") instanceof String lb ? ",\"label\":" + Http.q(lb) : "")
                .append('}');
          }
        }
        Http.json(out, 200, b.append(']').toString());
      }
      case "GET /beam/detached" -> {
        // This site's sessions that run in apksim's own window with no tab: what `"attach": ID` in a start may name.
        StringBuilder b = new StringBuilder("[");
        if (!"never".equals(agent.trust().get(o))) {
          for (Session x : sessions.values()) {
            if (!o.equals(x.site) || !x.attachable()) continue;
            if (b.length() > 1) b.append(',');
            b.append(x.detachedJson());
          }
        }
        Http.json(out, 200, b.append(']').toString());
      }
      case "DELETE /beam/saved" -> deleteSaved(o, null, out);
      case "POST /beam/upload" -> {
        Beam.Grant g = agent.take(r.param("upload"), Beam.Kind.UPLOAD, o);
        boolean namesDevice = g != null && namedDeviceUploads.remove(r.param("upload"));  // issue 519
        if (g == null) {
          Http.text(out, 403, "no such upload (each start's lasts two minutes and is used once): start again");
          return;
        }
        long length = r.chunked() ? -1 : r.contentLength();
        if (length < 0 && !r.chunked()) {
          Http.text(out, 411, "send the APK as the request body");
          return;
        }
        Catalog.App a;
        try {
          // The hash checked before the file is stored or the warmer hears of it (it would run it).
          a = catalog.upload(r.content(), length, g.name(), g.launch(), g.sha256());
        } catch (IOException e) {
          Http.text(out, 400, e.getMessage());
          return;
        }
        String got = g.sha256();
        System.err.printf("[beam] %s sent %s (%d MB)%n", o, a.name(), Files.size(a.path()) >> 20);
        if (deviceOf(g.launch()) != null) {
          // Issue 626: the build reached this Mac for a device session: it goes on the device now, as from the cache.
          List<String> dl = deviceInstall(o, a, got, g.launch(), out);
          if (dl == null) return;
          Http.json(out, 200, "{\"app\":" + Http.q(a.id()) + ",\"token\":" + Http.q(agent.grant(Beam.Kind.SESSION, o, a.id(), got, a.name(), dl, null, 1, g.label()))
              + ",\"device\":" + Http.q(deviceOf(dl)) + "}");
          return;
        }
        String seed = null;
        if (g.extra() != null && g.extra().startsWith("@")) {
          try {
            seed = savedSeed(o, g.extra(), a.path());
            if (seed != null && namesDevice) reopenedNamedDevice.add(seed);
          } catch (IOException e) {
            Http.text(out, 409, e.getMessage());
            return;
          }
        } else if (g.extra() != null) {
          try {
            seed = beamSeed(o, g.extra(), a.path());
          } catch (IOException e) {
            dataNeeded(out, o, g.protocol(), a, got, a.launch(), null, g.label(), e);
            return;
          }
        }
        Http.json(out, 200, "{\"app\":" + Http.q(a.id()) + ",\"token\":" + Http.q(agent.grant(Beam.Kind.SESSION, o, a.id(), got, a.name(), a.launch(), seed, 1, g.label()))
            + (seed == null ? "" : ",\"data\":true") + (g.extra() != null && g.extra().startsWith("@") ? localAnswer(g.extra()) : "") + "}");
      }
      case "POST /beam/upload-data" -> {
        // Issue 173: the pack the agent could not download (the page's server behind a sign-in), sent by the tab.
        Beam.Grant g = agent.take(r.param("upload"), Beam.Kind.DATA, o);
        if (g == null) {
          Http.text(out, 403, "no such data upload (each lasts two minutes and is used once): start again");
          return;
        }
        Catalog.App a = catalog.find(g.app());
        if (a == null || !Files.isRegularFile(a.path(), java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
          Http.text(out, 410, "this Mac no longer has the app's build: start again");
          return;
        }
        long length = r.chunked() ? -1 : r.contentLength();
        if (length < 0 && !r.chunked()) {
          Http.text(out, 411, "send the data as the request body");
          return;
        }
        String seed;
        try {
          seed = seedUpload(o, r.content(), length, a.path());
        } catch (IOException | RuntimeException e) {  // a malformed zip may throw either
          Http.text(out, 400, "the session's data was refused: " + e.getMessage());
          return;
        }
        Http.json(out, 200, "{\"app\":" + Http.q(a.id()) + ",\"token\":" + Http.q(agent.grant(Beam.Kind.SESSION, o, a.id(), g.sha256(), a.name(), g.launch(), seed, 1, g.label()))
            + ",\"data\":true}");
      }
      case "GET /ws" -> {
        // Issue 497: a running session's inspector-only socket, for the page that started it: its origin and the key
        // its own socket was sent (`f KEY`), as for its files and log.
        String ins = r.param("inspect");
        if (ins != null && ins.matches("[0-9a-f]{12}")) {
          Session x = sessions.get(ins);
          String key = r.param("key");
          if (x == null || x.fileKey == null || key == null || !java.security.MessageDigest.isEqual(key.getBytes(StandardCharsets.UTF_8),
              x.fileKey.getBytes(StandardCharsets.UTF_8)) || !o.equals(x.site)) {
            Http.text(out, 404, "no such session (or it has ended)");
            return;
          }
          inspectorSocket(r, s, in, out, x);
          return;
        }
        // Issue 529: the page that started a held session, reloaded: its origin, its key (`f KEY`) and the hold's token.
        String rj = r.param("rejoin");
        if (rj != null) {
          Session x = rj.matches("[0-9a-f]{12}") ? sessions.get(rj) : null;
          String key = r.param("key");
          if (x == null || x.fileKey == null || key == null || !java.security.MessageDigest.isEqual(key.getBytes(StandardCharsets.UTF_8),
              x.fileKey.getBytes(StandardCharsets.UTF_8)) || !o.equals(x.site)) {
            Http.text(out, 404, "no such session (or it has ended)");
            return;
          }
          rejoinSocket(r, s, in, out, x);
          return;
        }
        String why = Beam.protocolProblem(r.param("protocol"));
        if (why != null) {
          Http.text(out, 409, why);  // the grant stays for a page that asks again in one this agent speaks
          return;
        }
        String at = r.param("attach");
        if (at != null) {
          Beam.Grant g = agent.take(r.param("token"), Beam.Kind.ATTACH, o);
          if (g == null || !at.equals(g.extra())) {
            Http.text(out, 403, "this session was not granted to this page (POST /beam/start with \"attach\")");
            return;
          }
          attachSocket(r, s, in, out, sessions.get(at));
          return;
        }
        Beam.Grant g = agent.take(r.param("token"), Beam.Kind.SESSION, o);
        if (g == null || !g.app().equals(r.param("app"))) {
          Http.text(out, 403, "this session was not started by this page (start it again)");
          return;
        }
        websocket(r, s, in, out, o, g.extra(), g.label());
      }
      default -> Http.text(out, 404, "not found");
    }
  }

  /**
   * `POST /beam/start {"sha256", "name", "size", "options", "ticket", "url", "source", "data"}`: the prompt (for a new
   * origin), then a grant. A build the agent lacks comes from `source` when its owner allows that address (issue 177),
   * else from the page's server with the ticket, else the tab sends it (`need: upload`, with `why`).
   */
  /** JSON bodies of addApp and beamStart: room for 256 KB of --sdcard-file and --data-file contents as base64, and the rest. */
  private static final int BODY_MAX = 400 * 1024;

  // ---------------------------------------------------------------- device sessions (issue 626)

  /** The agent's own mark in a device start's launch: the page agreed to uninstall a copy signed by another key. */
  static final String DEVICE_UNINSTALL = "--beam-device-uninstall";

  /**
   * The `need: "uninstall"` answers given (origin, serial, build -> when): `"uninstall": true` is honoured only for a
   * start that follows one within 10 minutes, so a page cannot erase an app's data on the phone without the round trip
   * through its user that the answer asks for. Bounded: cleared when it grows past 1024.
   */
  private final Map<String, Long> uninstallAsked = new java.util.concurrent.ConcurrentHashMap<>();

  /** Where the agent keeps what a device session's inspector needs (issue 707): markers of proxy settings to put back, and its CA. */
  Path deviceProxyDir() {
    return state.resolve("beam").resolve("device-proxy");
  }

  Path inspectorCaDir() {
    return state.resolve("beam").resolve("inspector-ca");
  }

  private void ensureInspectorCa() throws IOException {
    try {
      dev.apksim.net.DeviceCa.ensure(inspectorCaDir());
    } catch (IOException e) {
      // The page gets the reason without this Mac's folder names; the agent's log has them.
      System.err.println("[beam] the inspector's CA: " + e);
      throw new IOException("this Mac's inspector CA could not be made or read (the agent's log says why; its files are in the agent's state folder, beam/inspector-ca)");
    }
  }

  /** What GET /beam/devices last said of each ready device, for the session's `i` message. */
  private final Map<String, DeviceTarget.Device> deviceInfo = new java.util.concurrent.ConcurrentHashMap<>();

  /** Why this origin may not list or use this Mac's devices now, or null when it may. */
  private String deviceRefusal(String o) {
    if (!store.devicesNow()) return "this Mac's owner has not allowed device sessions (GET /beam/hello says \"devices\": \"on\" when they may: apksim beam config devices on)";
    if (!agent.trusted(o)) return "this Mac's devices are for sites it trusts (apksim beam trust allow ORIGIN)";
    return null;
  }

  /** The serial a launch's device marker names, or null. */
  static String deviceOf(List<String> launch) {
    int i = launch.indexOf(Session.DEVICE_MARKER);
    return i >= 0 && i + 1 < launch.size() ? launch.get(i + 1) : null;
  }

  /**
   * Puts the build on the start's device (DeviceTarget.install) and answers the page itself when it cannot: `need:
   * uninstall` for a copy signed by another key (the page asks its user and starts again with `"uninstall": true`),
   * 409 with the reason otherwise. Returns the session's launch (without the uninstall mark), or null once answered.
   */
  private List<String> deviceInstall(String o, Catalog.App a, String sha, List<String> launch, OutputStream out) throws IOException {
    String serial = deviceOf(launch);
    if (!store.devicesNow() || !agent.trusted(o)) {
      Http.text(out, 403, deviceRefusal(o));
      return null;
    }
    String refused = DeviceTarget.refusal(serial, DeviceTarget.state(serial));
    if (refused != null) {
      Http.text(out, 409, refused);
      return null;
    }
    String pkg = DeviceTarget.packageOf(a.path());
    System.err.printf("[beam] %s: installing %s on the device %s%n", o, a.name(), serial);
    String asked = o + " " + serial + " " + sha;
    Long at = uninstallAsked.get(asked);
    boolean uninstall = launch.contains(DEVICE_UNINSTALL) && at != null && System.currentTimeMillis() - at < 600_000;
    String need;
    try {
      need = DeviceTarget.install(serial, a.path(), sha, uninstall);
    } catch (IOException e) {
      Http.text(out, 409, "the device " + serial + ": " + e.getMessage());
      return null;
    }
    if (uninstall) uninstallAsked.remove(asked);
    if (need != null) {
      if (uninstallAsked.size() > 1024) uninstallAsked.clear();
      uninstallAsked.put(asked, System.currentTimeMillis());
      Http.json(out, 200, "{\"need\":\"uninstall\",\"package\":" + Http.q(pkg == null ? "" : pkg) + ",\"why\":"
          + Http.q(need.substring("need-uninstall: ".length())) + "}");
      return null;
    }
    if (!deviceInfo.containsKey(serial)) {
      try {
        for (DeviceTarget.Device d : DeviceTarget.list()) if (d.serial().equals(serial)) deviceInfo.put(serial, d);
      } catch (IOException e) {
        // the i message then names the serial alone
      }
    }
    List<String> l = new ArrayList<>(launch);
    l.remove(DEVICE_UNINSTALL);
    return l;
  }

  /** `targetDevice` of a device session's `i` message. */
  String deviceInfoJson(String serial) {
    DeviceTarget.Device d = deviceInfo.get(serial);
    return "{\"serial\":" + Http.q(serial) + ",\"model\":" + Http.q(d == null ? "" : d.model()) + ",\"sdk\":" + (d == null ? 0 : d.sdk())
        + (d != null && d.width() > 0 && d.height() > 0 ? ",\"width\":" + d.width() + ",\"height\":" + d.height() : "") + "}";
  }

  /** Issue 641: a device session's `device` field is the attached device's own size, never the simulator's preset ("phone"); none when unknown. */
  private String deviceSizeField(String serial) {
    DeviceTarget.Device d = deviceInfo.get(serial);
    return d != null && d.width() > 0 && d.height() > 0 ? ",\"device\":\"" + d.width() + "x" + d.height() + "\"" : "";
  }

  /**
   * `POST /beam/start {"attach": ID, "protocol": P}`: a page of the site that started a detached session asks for it
   * back. As for any start: a trusted site gets its grant, another's is for the Mac's owner to say (the app may show by
   * now what was typed into the window with no page watching).
   */
  private void attachStart(Map<?, ?> body, String o, OutputStream out) throws IOException {
    Object proto = body.get("protocol");
    String why = Beam.protocolProblem(proto == null ? null : proto instanceof Number n ? Long.toString(n.longValue()) : String.valueOf(proto));
    if (why != null) {
      Http.text(out, 409, why);
      return;
    }
    if (!(body.get("attach") instanceof String id) || !id.matches("[0-9a-f]{12}")) {
      throw new IOException("\"attach\" takes a detached session's id (GET /beam/detached)");
    }
    Session x = sessions.get(id);
    // Only the site it came from: another learns nothing, not even that it runs.
    if (x == null || x.ending() || !o.equals(x.site)) {
      Http.text(out, 404, "no detached session " + id + " from " + o + " on this Mac (GET /beam/detached lists them)");
      return;
    }
    String not = x.notAttachable();
    if (not == null && !agent.allowedAttach(o, x.app.name(), () -> !x.ending() && x.detached)) {
      Http.text(out, 403, "this Mac's owner did not allow " + o + " to take the app back");
      return;
    }
    // Again after the dialog, which may have waited minutes: the window closed, or another tab of the site took it.
    if (not == null) not = x.notAttachable();
    if (not != null) {
      Http.text(out, 409, not);
      return;
    }
    Http.json(out, 200, "{\"attach\":" + Http.q(id) + ",\"app\":" + Http.q(x.app.id()) + ",\"token\":"
        + Http.q(agent.grant(Beam.Kind.ATTACH, o, x.app.id(), null, x.app.name(), List.of(), id)) + "}");
  }

  private static final Set<String> ART_BEAM_UNSUPPORTED = Set.of("--network-host", "--network-trust", "--video", "--rec", "--move-shared-data");

  private void beamStart(Http.Request r, String o, OutputStream out) throws IOException {
    long length = r.chunked() ? -1 : r.contentLength();
    byte[] raw = r.content().readNBytes((int) Math.min(BODY_MAX + 1, length < 0 ? Long.MAX_VALUE : length));
    if (raw.length > BODY_MAX) {
      Http.text(out, 413, "the request body is limited to " + BODY_MAX / 1024 + " KB");
      return;
    }
    String sha, name, ticket, from, data, source, pageLabel, local = null;
    long size;
    int protocol;
    List<String> launch;
    boolean namesDevice = false;  // issue 519: a reopened save's start whose options name a --device
    try {
      if (!(Json.parse(new String(raw, StandardCharsets.UTF_8)) instanceof Map<?, ?> body)) throw new IOException("expected a JSON object");
      if (artEngine) {
        for (String key : List.of("attach", "saved", "dataFrom", "data", "device", "relay", "inspect", "adb")) {
          if (body.get(key) == null || Boolean.FALSE.equals(body.get(key))) continue;
          Http.text(out, 409, key + " is unavailable with beam --engine art");
          return;
        }
      }
      if (body.get("attach") != null) {
        attachStart(body, o, out);
        return;
      }
      ticket = body.get("ticket") instanceof String t && t.length() <= 300 ? t : null;
      from = body.get("url") instanceof String u && u.length() <= 2000 ? u : null;
      source = body.get("source") instanceof String u && u.length() <= 4000 ? u : null;
      // A local page can always upload the bytes. Do not fetch them on its behalf in offline mode.
      if (artEngine) source = ticket = null;
      // A ticket as the server mints them (BeamTicket: letters, digits, '.', '_', '-'): nothing else, so a site's ticket
      // can never be read as the agent's own marker for saved data ("@saved ID", "@from ID") once it rides in a grant.
      data = body.get("data") instanceof Map<?, ?> d && d.get("ticket") instanceof String dt && dt.matches("[A-Za-z0-9._-]{1,300}")
          && d.get("url") instanceof String du && du.length() <= 2000 && !du.contains(" ") ? dt + " " + du : null;
      // Issue 181: a saved session reopened (`saved`), or a build started on a copy of one's data (`dataFrom`).
      for (String k : List.of("saved", "dataFrom")) {
        Object v = body.get(k);
        if (v == null) continue;
        if (!(v instanceof String id) || !id.matches("[0-9a-f]{12}")) throw new IOException("\"" + k + "\" takes a saved session's id (GET /beam/saved)");
        if (local != null || data != null) throw new IOException("\"saved\", \"dataFrom\" and \"data\" each name the session's data: only one");
        local = (k.equals("saved") ? "@saved " : "@from ") + id;
      }
      Map<String, Object> rec = null;
      if (local != null) {
        rec = store.saved(local.substring(local.indexOf(' ') + 1));
        // Only the site it came from: another learns nothing, not even that it exists.
        if (rec == null || !o.equals(rec.get("site"))) {
          Http.text(out, 404, "no saved session " + local.substring(local.indexOf(' ') + 1) + " from " + o + " on this Mac (GET /beam/saved lists them)");
          return;
        }
      }
      Object h0 = body.get("sha256");
      if (h0 == null && local != null && local.startsWith("@saved ") && rec.get("sha256") instanceof String rh) h0 = rh;  // its own build
      if (!(h0 instanceof String h) || !h.matches("[0-9a-f]{64}")) throw new IOException("\"sha256\" (64 hex digits) is required");
      sha = h;
      if (local != null && local.startsWith("@saved ") && !sha.equals(rec.get("sha256"))) {
        throw new IOException("saved session " + rec.get("id") + " is another build's: start this build on a copy of its data with \"dataFrom\"");
      }
      Object proto = body.get("protocol");
      String why = Beam.protocolProblem(proto == null ? null : proto instanceof Number n ? Long.toString(n.longValue()) : String.valueOf(proto));
      if (why != null) {
        Http.text(out, 409, why);
        return;
      }
      protocol = proto == null ? 1 : Integer.parseInt(proto instanceof Number n ? Long.toString(n.longValue()) : String.valueOf(proto));
      name = body.get("name") instanceof String n ? n : rec != null && local.startsWith("@saved ") && rec.get("app") instanceof String an ? an : null;
      size = body.get("size") instanceof Number n ? n.longValue() : -1;
      List<String> given = new ArrayList<>();
      // A reopened session runs with the options it was saved with unless the page names them.
      boolean fromSaved = body.get("options") == null && rec != null && local.startsWith("@saved ");
      Object opts = fromSaved ? rec.get("launch") : body.get("options");
      // Issue 276: the tab relay is the start's own opt-in, never carried over from a saved session's options.
      if (fromSaved && opts instanceof List<?> ol && (ol.contains("--tab-relay") || ol.contains("--network-inspect") || ol.contains("--no-network-inspect") || ol.contains(Session.ADB_MARKER))) {
        opts = ol.stream().filter(x -> !"--tab-relay".equals(x) && !"--network-inspect".equals(x) && !"--no-network-inspect".equals(x) && !Session.ADB_MARKER.equals(x)).toList();
      }
      if (opts instanceof List<?> l) {
        for (Object x : l) {
          if (!(x instanceof String str)) throw new IOException("\"options\" takes strings");
          given.add(str);
        }
      }
      launch = Catalog.launchOptions(given);
      if (artEngine) for (String option : launch) {
        if (ART_BEAM_UNSUPPORTED.contains(option)) throw new IOException(option + " is unavailable with beam --engine art");
      }
      namesDevice = !fromSaved && launch.contains("--device");
      // Issue 371: the network inspector for this session, if this Mac's owner allows it (`inspect-network optional|on`).
      Object inspect = body.get("inspect");
      if (inspect != null && !(inspect instanceof Boolean)) throw new IOException("\"inspect\" takes true or false");
      if (Boolean.TRUE.equals(inspect) && body.get("device") != null && !store.devicesInspectNow()) {
        Http.text(out, 409, "this Mac's owner has not allowed the network inspector on a device (GET /beam/hello says \"devicesInspect\": \"on\" when a device start may ask for it:"
            + " apksim beam config devices-inspect on; it points the device's proxy setting at this Mac while the session runs)");
        return;
      }
      if (Boolean.TRUE.equals(inspect) && body.get("device") == null && store.config.inspectNetwork().equals("off")) {
        Http.text(out, 409, "this Mac's owner has not allowed the network inspector (GET /beam/hello says \"inspect\": \"optional\" or \"on\" when it may be asked for: apksim beam config inspect-network optional)");
        return;
      }
      // Issue 380: the page's own tag for this setup, saved with the session and listed in GET /beam/saved. A reopened
      // session keeps the one it was saved with (a label named on that start is ignored).
      Object lb = body.get("label");
      if (lb != null && !(lb instanceof String ls && ls.length() <= 100 && ls.matches("[\\x20-\\x7e]*"))) {
        throw new IOException("\"label\" takes up to 100 printable ASCII characters");
      }
      pageLabel = lb instanceof String ls && !ls.isEmpty() ? ls : null;
      // Issue 397: an adb device for this session on this Mac's loopback, if its owner allows it (`allow-adb on`).
      Object adb = body.get("adb");
      if (adb != null && !(adb instanceof Boolean)) throw new IOException("\"adb\" takes true or false");
      if (Boolean.TRUE.equals(adb)) {
        if (!store.allowAdbNow()) {
          Http.text(out, 409, "this Mac's owner has not allowed an adb device (GET /beam/hello says \"adb\": true when a start may ask for one: apksim beam config allow-adb on)");
          return;
        }
        launch = new ArrayList<>(launch);
        launch.add(Session.ADB_MARKER);  // the agent's own: Catalog.launchOptions does not let a page name it
      }
      Object relay = body.get("relay");
      if (relay != null && !(relay instanceof Boolean)) throw new IOException("\"relay\" takes true or false");
      if (Boolean.TRUE.equals(relay)) {
        if (protocol < 3) {
          Http.text(out, 409, "\"relay\" is protocol 3's: name \"protocol\": 3 (GET /beam/hello says \"relay\": true when this Mac's apksim has it)");
          return;
        }
        launch = new ArrayList<>(launch);
        launch.add("--tab-relay");  // the agent's own: Catalog.launchOptions does not let a page name it
      }
      // Issue 626: a session on a real device attached over adb, where this Mac's owner allows it.
      Object dev = body.get("device");
      Object un = body.get("uninstall");
      if (un != null && !(un instanceof Boolean)) throw new IOException("\"uninstall\" takes true or false");
      if (dev != null) {
        if (!(dev instanceof String serial) || !serial.matches(DeviceHandoff.SERIAL)) throw new IOException("\"device\" takes a serial (GET /beam/devices lists them)");
        String no = deviceRefusal(o);
        if (no != null) {
          Http.text(out, 403, no);
          return;
        }
        List<String> simulated = new ArrayList<>(given);
        if (!simulated.isEmpty()) {
          throw new IOException("a device session takes no launch options (they are the simulator's): " + String.join(" ", simulated));
        }
        if (local != null || data != null) throw new IOException("a device session starts from the device's own data: no \"saved\", \"dataFrom\" or \"data\"");
        if (Boolean.TRUE.equals(body.get("relay"))) throw new IOException("a device session has no tab relay");
        String state = DeviceTarget.state(serial);
        String refused = DeviceTarget.refusal(serial, state);
        if (refused != null) {
          Http.text(out, 409, refused);
          return;
        }
        for (Session x : sessions.values()) {
          if (serial.equals(x.deviceSerial())) {
            Http.text(out, 409, "the device " + serial + " already runs a session (one at a time on a device)");
            return;
          }
        }
        launch = new ArrayList<>(List.of(Session.DEVICE_MARKER, serial));
        if (Boolean.TRUE.equals(adb) && store.allowAdbNow()) launch.add(Session.ADB_MARKER);  // the whole shell, as for a simulated session
        if (Boolean.TRUE.equals(un)) launch.add(DEVICE_UNINSTALL);
        // Issue 707: the inspector on the device, for a start that asks while the owner allows it (checked above). Its CA
        // is made here, by the one agent, before any bridge reads it.
        if (Boolean.TRUE.equals(inspect)) {
          ensureInspectorCa();
          launch.add(Session.DEVICE_INSPECT);
        }
        inspect = Boolean.FALSE;
      }
      if (Boolean.TRUE.equals(inspect)) {
        launch = new ArrayList<>(launch);
        launch.add("--network-inspect");  // likewise the agent's own: the session's instance runs the inspector
      } else if (Boolean.FALSE.equals(inspect) && !launch.contains(Session.DEVICE_MARKER)) {
        // Issue 389: under `inspect-network on` the setting is the default, and this start declines it (no network engine).
        launch = new ArrayList<>(launch);
        launch.add("--no-network-inspect");
      }
    } catch (IOException | RuntimeException e) {
      Http.text(out, 400, String.valueOf(e.getMessage()));
      return;
    }
    if (local != null && savedOpen(local.substring(local.indexOf(' ') + 1))) {
      Http.text(out, 409, "saved session " + local.substring(local.indexOf(' ') + 1) + " is open in another tab on this Mac: close it first");
      return;
    }
    if (size > maxUploadMb << 20) {
      Http.text(out, 413, "too large: " + (size >> 20) + " MB (this Mac takes up to " + maxUploadMb + " MB)");
      return;
    }
    if (!agent.allowed(o, name, size, artEngine)) {
      Http.text(out, 403, "this Mac's owner did not allow " + o + " to run apps here");
      return;
    }
    Catalog.App a = catalog.byHash(sha, name, launch);
    String via = "cache";
    String why = null;
    String label = name == null ? sha.substring(0, 12) : name;
    if (a == null && source != null) {
      // Issue 177: from where the page says the build is (an artifact store), only if this Mac's owner allowed it.
      java.net.URI u = agent.downloadAllowed(source);
      if (u == null) {
        why = "this Mac's owner has not allowed downloads from that address on " + sourceSite(source)
            + " (apksim beam config allow-download URL)";
      } else {
        try {
          a = beamFetchSource(o, u, sha, name, size, launch);
          via = "source";
        } catch (IOException e) {
          why = "from " + sourceSite(source) + ": " + e.getMessage();
        }
      }
      if (a == null) System.err.println("[beam] could not download " + label + " for " + o + ": " + why);
    }
    if (a == null && ticket != null && from != null) {
      // Phase 2: from the page's own server, with the ticket it was given; the tab relays it only if this fails.
      try {
        a = beamFetch(o, from, ticket, sha, name, size, launch);
        via = "download";
      } catch (IOException e) {
        why = (why == null ? "" : why + "; ") + (source == null ? "" : "from the page's server: ") + e.getMessage();
        System.err.println("[beam] could not download " + label + " from " + o + ": " + e.getMessage());
      }
    }
    if (a != null && deviceOf(launch) != null) {
      List<String> dl = deviceInstall(o, a, sha, launch, out);
      if (dl == null) return;
      Http.json(out, 200, "{\"app\":" + Http.q(a.id()) + ",\"token\":" + Http.q(agent.grant(Beam.Kind.SESSION, o, a.id(), sha, a.name(), dl, null, 1, pageLabel))
          + ",\"via\":" + Http.q(via) + ",\"device\":" + Http.q(deviceOf(dl)) + "}");
      sweepBeam();
      return;
    }
    if (a != null) {
      String seed = null;
      if (local != null) {
        try {
          seed = savedSeed(o, local, a.path());
          if (seed != null && namesDevice && local.startsWith("@saved ")) reopenedNamedDevice.add(seed);
        } catch (IOException e) {
          Http.text(out, 409, e.getMessage());
          sweepBeam();
          return;
        }
      } else if (data != null) {
        try {
          seed = beamSeed(o, data, a.path());
        } catch (IOException e) {
          dataNeeded(out, o, protocol, a, sha, launch, via, pageLabel, e);
          sweepBeam();  // after the answer, with its data grant holding the build
          return;
        }
      }
      Http.json(out, 200, "{\"app\":" + Http.q(a.id()) + ",\"token\":" + Http.q(agent.grant(Beam.Kind.SESSION, o, a.id(), sha, a.name(), launch, seed, 1, pageLabel))
          + ",\"via\":" + Http.q(via) + (seed == null ? "" : ",\"data\":true") + localAnswer(local) + "}");
      sweepBeam();  // after the answer, with this start's grant holding its build
      return;
    }
    String uploadGrant = agent.grant(Beam.Kind.UPLOAD, o, null, sha, name, launch, local != null ? local : data, protocol, pageLabel);
    // Issue 519: the upload makes the reopened copy, and must know the start named a device. Bounded: a grant never
    // used leaves its token here, so the set is emptied when it has grown (those starts then run on the saved device).
    if (namesDevice && local != null && local.startsWith("@saved ")) {
      if (namedDeviceUploads.size() >= 4096) namedDeviceUploads.clear();
      namedDeviceUploads.add(uploadGrant);
    }
    Http.json(out, 200, "{\"need\":\"upload\",\"upload\":" + Http.q(uploadGrant)
        + (why == null ? "" : ",\"why\":" + Http.q(why)) + "}");
  }

  /**
   * The agent downloads a build from the server the page came from (docs/beam.md, phase 2): only from that page's own
   * origin (a page could make it fetch nothing it could not fetch itself), only `/api/beam/apk` with the ticket, no
   * redirects (a sign-in page behind single sign-on is a failure, not a place to go), an APK's content type, within
   * --max-upload, and the hash the page named checked before the file is stored. Throws why it could not.
   */
  /** A download address on the page's own site and at this path only (the page could fetch it itself), or throws. */
  private static java.net.URI pageAddress(String origin, String from, String path) throws IOException {
    java.net.URI u;
    try {
      u = new java.net.URI(from);
    } catch (java.net.URISyntaxException e) {
      throw new IOException("not a URL");
    }
    String scheme = u.getScheme() == null ? "" : u.getScheme().toLowerCase(Locale.ROOT);
    if (!(scheme.equals("http") || scheme.equals("https")) || u.getHost() == null || u.getRawUserInfo() != null
        || u.getRawQuery() != null || u.getRawFragment() != null || u.getRawPath() == null || !u.getRawPath().endsWith(path)) {
      throw new IOException("not the server's address for it");
    }
    int port = u.getPort();
    boolean defaultPort = port == -1 || scheme.equals("http") && port == 80 || scheme.equals("https") && port == 443;
    String own = scheme + "://" + u.getHost().toLowerCase(Locale.ROOT) + (defaultPort ? "" : ":" + port);
    if (!own.equals(origin.toLowerCase(Locale.ROOT))) throw new IOException("the address is not the page's own site (" + own + ")");
    return u;
  }

  private Catalog.App beamFetch(String origin, String from, String ticket, String sha, String name, long size, List<String> launch)
      throws IOException {
    java.net.URI u = pageAddress(origin, from, "/api/beam/apk");
    return beamDownloadApk(origin, u.resolve(u.getRawPath() + "?ticket=" + java.net.URLEncoder.encode(ticket, StandardCharsets.UTF_8)),
        null, false, sha, name, size, launch);
  }

  /**
   * Issue 177: a build from where the page says it is (`source`, an artifact store the Mac reaches), on an address this
   * Mac's owner allowed (`apksim beam config allow-download`). As from the page's server, but a redirect is followed
   * when it stays on an allowed address (artifact stores hand out signed addresses), and a store's generic binary type
   * is taken too (the hash, checked before anything is stored, says what the file is). No credentials are sent.
   */
  private Catalog.App beamFetchSource(String origin, java.net.URI u, String sha, String name, long size, List<String> launch)
      throws IOException {
    return beamDownloadApk(origin, u, agent::downloadAllowed, true, sha, name, size, launch);
  }

  /**
   * `POST /beam/allow` (issue 472): a trusted site asks the Mac's owner to allow one loopback target, by a dialog that
   * names the site and the target. Exactly one of `{"forward": "http://127.0.0.1:8001/api"}`, `{"loopback": 8001}`,
   * `{"host": "127.0.0.1:8001"}`; loopback targets only (127.0.0.1 or localhost, with a port, never the agent's own).
   * Allow writes what `apksim beam config forward-allow|allow-loopback|allow-host` would; the next start reads it, no
   * restart. 403 for a site that is not trusted or when the owner said no; revoking stays with the CLI.
   */
  private void beamAllow(Http.Request r, String o, OutputStream out) throws IOException {
    if (!agent.trusted(o)) {
      Http.text(out, 403, "only a site this Mac's owner has trusted may ask (a first start asks for that: GET /beam/hello says \"trusted\")");
      return;
    }
    long length = r.chunked() ? -1 : r.contentLength();
    byte[] raw = r.content().readNBytes((int) Math.min(4097, length < 0 ? Long.MAX_VALUE : length));
    if (raw.length > 4096) {
      Http.text(out, 413, "the request body is limited to 4 KB");
      return;
    }
    Map<?, ?> body;
    try {
      if (!(Json.parse(new String(raw, StandardCharsets.UTF_8)) instanceof Map<?, ?> m)) throw new IOException("expected a JSON object");
      body = m;
    } catch (IOException | RuntimeException e) {
      Http.text(out, 400, "expected a JSON object with one of \"forward\", \"loopback\" or \"host\"");
      return;
    }
    if (body.size() != 1) {
      Http.text(out, 400, "name exactly one of \"forward\", \"loopback\" or \"host\"");
      return;
    }
    String kind = String.valueOf(body.keySet().iterator().next());
    Object v = body.get(kind);
    String target;
    switch (kind) {
      case "forward" -> {
        target = v instanceof String str ? str : null;
        java.net.URI u = null;
        try {
          if (target != null) u = new java.net.URI(target);
        } catch (java.net.URISyntaxException e) {
          // refused below
        }
        String host = u == null || u.getHost() == null ? "" : u.getHost().toLowerCase(java.util.Locale.ROOT);
        if (u == null || !"http".equalsIgnoreCase(u.getScheme()) || !(host.equals("127.0.0.1") || host.equals("localhost"))
            || u.getPort() < 1 || u.getPort() > 65535 || u.getPort() == port) {
          Http.text(out, 400, "\"forward\" takes an http URL prefix on 127.0.0.1 or localhost with a port (not the agent's own), such as http://127.0.0.1:8001/api");
          return;
        }
        try {
          new ForwardAllow().add(target);
        } catch (IllegalArgumentException e) {
          Http.text(out, 400, e.getMessage());
          return;
        }
      }
      case "loopback" -> {
        int n = v instanceof Number num && num.doubleValue() == Math.rint(num.doubleValue()) ? num.intValue()
            : v instanceof String str && str.matches("[0-9]{1,5}") ? Integer.parseInt(str) : 0;
        if (n < 1 || n > 65535 || n == port) {
          Http.text(out, 400, "\"loopback\" takes one port of 1 to 65535 (not the agent's own)");
          return;
        }
        target = String.valueOf(n);
        List<String> have = new java.util.ArrayList<>(java.util.Arrays.asList(store.readConfig().allowLoopback().split(",")));
        if (!have.contains(target) && have.stream().filter(x -> !x.isEmpty()).count() >= BeamStore.LOOPBACK_MAX) {
          Http.text(out, 409, "this Mac already allows " + BeamStore.LOOPBACK_MAX + " loopback ports (apksim beam config allow-loopback)");
          return;
        }
      }
      case "host" -> {
        HostAllow.Target t = v instanceof String str ? HostAllow.parse(str) : null;
        if (t == null || !(t.addr().equals("127.0.0.1") || t.addr().equals("localhost")) || t.port() < 1 || t.port() == port) {
          Http.text(out, 400, "\"host\" takes 127.0.0.1:PORT or localhost:PORT (not the agent's own port)");
          return;
        }
        target = t.toString();
      }
      default -> {
        Http.text(out, 400, "name exactly one of \"forward\", \"loopback\" or \"host\"");
        return;
      }
    }
    final String tg = target;
    java.util.function.BooleanSupplier already = () -> switch (kind) {
      case "forward" -> store.forwardAllowNow().allows(tg);
      case "loopback" -> java.util.Arrays.asList(store.readConfig().allowLoopback().split(",")).contains(tg);
      default -> new HostAllow(agent.hosts()).allows(tg);
    };
    if (already.getAsBoolean()) {
      Http.json(out, 200, "{\"allowed\":true,\"already\":true}");
      return;
    }
    if (!agent.allowedToAllow(o, kind, target, already)) {
      Http.text(out, 403, "this Mac's owner did not allow it");
      return;
    }
    synchronized (store) {
      BeamStore.Config c = store.readConfig();
      switch (kind) {
        case "forward" -> {
          List<String> now = new java.util.ArrayList<>(c.forwardAllow());
          if (!now.contains(target)) now.add(target);
          store.writeConfigFile(c.withForwardAllow(now));
        }
        case "loopback" -> {
          String have = c.allowLoopback();
          String ps = BeamStore.ports(have.isEmpty() ? target : have + "," + target);
          if (ps == null) {
            Http.text(out, 409, "this Mac now allows the most loopback ports (apksim beam config allow-loopback)");
            return;
          }
          store.writeConfigFile(c.withLoopback(ps));
        }
        default -> agent.setHost(target, true);
      }
    }
    Http.json(out, 200, "{\"allowed\":true,\"already\":false}");
  }

  private static final String UNTRUSTED_SWITCH =
      "{\"result\":\"untrusted\",\"error\":\"only a site this Mac's owner has trusted may ask (GET /beam/hello says \\\"trusted\\\")\"}";

  /** `POST /beam/version {"version": "X.Y.Z", "when": "before"|"after"}` (issue 768, {@link VersionSwitch}). */
  private void beamVersion(Http.Request r, String o, OutputStream out) throws IOException {
    if (!agent.trusted(o)) {
      Http.json(out, 403, UNTRUSTED_SWITCH);
      return;
    }
    long length = r.chunked() ? -1 : r.contentLength();
    byte[] raw = r.content().readNBytes((int) Math.min(1025, length < 0 ? Long.MAX_VALUE : length));
    String to = null, when = null;
    try {
      // The version and when, nothing else: a page cannot say where a release comes from.
      if (raw.length <= 1024 && Json.parse(new String(raw, StandardCharsets.UTF_8)) instanceof Map<?, ?> m
          && java.util.Set.of("version", "when").containsAll(m.keySet()) && m.get("version") instanceof String v
          && (!m.containsKey("when") || "before".equals(m.get("when")) || "after".equals(m.get("when")))) {
        to = v;
        when = (String) m.get("when");
      }
    } catch (IOException | RuntimeException e) {
      // refused as invalid below
    }
    VersionSwitch.Answer a = versionSwitch.request(o, to, when);
    Http.json(out, a.http(), a.json());
  }

  /** The agent's version switch; null for serve. Set before the first request is accepted. */
  private VersionSwitch versionSwitch;
  /** True once a switch is being pinned: no session starts on an agent about to end. Guarded by `sessions`. */
  private boolean switching;
  /** Starts and uploads being answered now (their grant or session is yet to come). Guarded by `sessions`. */
  private int starting;

  private VersionSwitch newVersionSwitch() {
    return new VersionSwitch(agent, new VersionSwitch.Host() {
      @Override public boolean inUse() {
        synchronized (sessions) {
          return !sessions.isEmpty() || starting > 0 || agent.starting();
        }
      }

      @Override public boolean close() {
        synchronized (sessions) {
          if (inUse()) return false;
          switching = true;
          return true;
        }
      }

      @Override public void reopen() {
        synchronized (sessions) {
          switching = false;
        }
      }

      @Override public String when() {
        return store.readConfig().switchVersion();
      }

      @Override public void exit() {
        try {
          // Answers on their way, and what a session that just ended still tells its tab (its data is kept already).
          Thread.sleep(300);
          for (int i = 0; i < 50 && busy.get() > 0; i++) Thread.sleep(100);
        } catch (InterruptedException e) {
          // ends anyway
        }
        System.exit(0);
      }
    }, Beam.version(root), launchd);
  }

  /** Counts a start or upload in, or answers it with 503 when the agent is about to end for another release. */
  private boolean startBegins(OutputStream out) throws IOException {
    synchronized (sessions) {
      if (!switching) {
        starting++;
        return true;
      }
    }
    Http.text(out, 503, "apksim on this Mac is switching to another version: start again in a moment");
    return false;
  }

  private void startEnds() {
    synchronized (sessions) {
      starting--;
    }
  }

  /** `/beam/hello`'s `hosts` (issue 441): the targets a start's `--network-host` may name (`apksim beam config allow-host`), `[]` for none and for a site the owner has not trusted. */
  private String hostsJson() {
    return agent.hosts().stream().map(Http::q).collect(java.util.stream.Collectors.joining(",", "[", "]"));
  }

  /** `/beam/hello`'s `forward` (issue 426): the target prefixes this Mac's owner allows for forward rules, `[]` for none (a forward rule is then refused), and for a site the owner has not trusted, which is told nothing of this Mac's servers. */
  private String forwardJson() {
    return store.readConfig().forwardAllow().stream().map(Http::q).collect(java.util.stream.Collectors.joining(",", "[", "]"));
  }

  /** The site of a page's `source`, for messages (never its path or query, which may carry a signature). */
  private static String sourceSite(String source) {
    try {
      java.net.URI u = new java.net.URI(source);
      return u.getHost() == null ? "that address" : u.getHost();
    } catch (java.net.URISyntaxException e) {
      return "that address";
    }
  }

  /**
   * Downloads an APK into the catalog (its hash checked before it is stored). `hop`: whether a redirect may go to an
   * address (the parsed address, or null), up to 5; null follows none. `anyBinary`: also takes
   * application/octet-stream. Throws why not.
   */
  private Catalog.App beamDownloadApk(String origin, java.net.URI u, java.util.function.Function<String, java.net.URI> hop,
      boolean anyBinary, String sha, String name, long size, List<String> launch) throws IOException {
    if (size > maxUploadMb << 20) throw new IOException("too large");
    // Issue 674: when other builds are already stored in uploads/, reuse matching ZIP entries over HTTP Range,
    // verifying the rebuilt file's full SHA-256 against `sha` and falling back to a whole GET otherwise.
    dev.apksim.ZipRangeFetch.Result rf = dev.apksim.ZipRangeFetch.fetch(u.toString(),
        dev.apksim.ZipRangeFetch.Options.forBeam(hop, anyBinary, sha, catalog.uploadsDir(), maxUploadMb << 20));
    if (rf != null) {
      Catalog.App a = catalog.publishStaged(rf.path(), rf.sha256(), name, launch, sha);
      System.err.printf("[beam] %s: downloaded %s (%d MB: %d MB fetched, %d MB reused) itself%s%n", origin, a.name(),
          rf.bytes() >> 20, rf.fetchedBytes() >> 20, rf.reusedBytes() >> 20, hop != null ? " from " + u.getHost() : "");
      return a;
    }
    java.net.http.HttpClient client = java.net.http.HttpClient.newBuilder()
        .followRedirects(java.net.http.HttpClient.Redirect.NEVER).connectTimeout(java.time.Duration.ofSeconds(10)).build();
    for (int hops = 0; ; hops++) {
      java.net.http.HttpRequest req = java.net.http.HttpRequest.newBuilder(u).timeout(java.time.Duration.ofMinutes(10))
          .header("Accept", "application/vnd.android.package-archive" + (anyBinary ? ", application/octet-stream" : "")).GET().build();
      java.net.http.HttpResponse<InputStream> resp;
      try {
        resp = client.send(req, java.net.http.HttpResponse.BodyHandlers.ofInputStream());
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        throw new IOException("interrupted");
      }
      try (InputStream body = resp.body()) {
        int code = resp.statusCode();
        if (hop != null && List.of(301, 302, 303, 307, 308).contains(code)) {
          String loc = resp.headers().firstValue("location").orElse(null);
          if (loc == null) throw new IOException("the server answered " + code + " with no address");
          if (hops >= 5) throw new IOException("too many redirects");
          java.net.URI next;
          try {
            // A query-only address (`?sig=...`, a store refreshing a signature) keeps the path: URI.resolve would drop
            // its last segment (RFC 2396), asking for the folder instead of the build.
            String cur = u.toString(), base = cur.indexOf('?') < 0 ? cur : cur.substring(0, cur.indexOf('?'));
            next = hop.apply(loc.startsWith("?") ? base + loc : u.resolve(new java.net.URI(loc)).toString());
          } catch (java.net.URISyntaxException | IllegalArgumentException e) {
            next = null;
          }
          if (next == null) throw new IOException("the server redirected to an address this Mac does not download from");
          u = next;
          continue;
        }
        if (code != 200) throw new IOException("the server answered " + code);
        String type = resp.headers().firstValue("content-type").orElse("");
        if (!(type.startsWith("application/vnd.android.package-archive") || anyBinary && type.startsWith("application/octet-stream"))) {
          throw new IOException("the server sent " + (type.isEmpty() ? "no content type" : type) + ", not an APK");
        }
        long length = resp.headers().firstValueAsLong("content-length").orElse(-1);
        if (length > maxUploadMb << 20) throw new IOException("too large: " + (length >> 20) + " MB");
        Catalog.App a = catalog.upload(body, length, name, launch, sha);
        System.err.printf("[beam] %s: downloaded %s (%d MB) itself%s%n", origin, a.name(), Files.size(a.path()) >> 20,
            hop != null ? " from " + u.getHost() : "");
        return a;
      }
    }
  }

  /**
   * The cache state of each app the catalog lists (`--apps`), for `/api/status`. Never an upload's or URL add's id:
   * those are unlisted capabilities, shown only to whoever has them (`GET /api/apps/ID`).
   */
  private String catalogCaches() {
    StringBuilder b = new StringBuilder("[");
    for (Catalog.App a : catalog.listed()) {
      if (b.length() > 1) b.append(',');
      b.append("{\"id\":").append(Http.q(a.id())).append(",\"name\":").append(Http.q(a.name()))
          .append(",\"cache\":").append(Http.q(warmer.state(a)));
      String d = warmer.detail(a);
      if (!d.isEmpty()) b.append(",\"detail\":").append(Http.q(d));
      b.append('}');
    }
    return b.append(']').toString();
  }

  private String status() {
    StringBuilder b = new StringBuilder("{\"apksim\":").append(Http.q(Beam.version(root))).append(",\"max\":").append(max).append(",\"idleLimitS\":").append(idleSeconds)
        .append(",\"maxUploadMb\":").append(maxUploadMb).append(",\"uptimeS\":").append((System.currentTimeMillis() - startedAt) / 1000)
        .append(",\"warmLaunches\":").append(System.getProperty("os.name", "").toLowerCase(Locale.ROOT).contains("mac"))
        .append(",\"share\":").append(allowShare).append(",\"rejoinS\":").append(rejoinGraceSeconds).append(",\"apps\":").append(catalogCaches()).append(",\"sessions\":[");
    boolean first = true;
    for (Session s : sessions.values()) {
      if (!first) b.append(',');
      first = false;
      b.append(s.json());
    }
    return b.append("]}").toString();
  }

  // ---------------------------------------------------------------- who may ask

  /** On a loopback bind, only requests addressed to a loopback name (a DNS-rebinding page names its own host). */
  private boolean hostAllowed(Http.Request r) {
    if (!loopbackBind) return true;
    if (r.headers().containsKey(PROXIED)) return true;  // a loopback proxy's request (--trust-proxy): see forwarded()
    String host = r.header("host");
    if (host == null) return false;
    // The public origin's own host (--public-origin), as a proxy that keeps Host sends it.
    if (publicOrigin != null && publicOrigin.equals(origin(publicOrigin.substring(0, publicOrigin.indexOf(':')) + "://" + host))) return true;
    String h = host.startsWith("[") ? host.substring(0, host.indexOf(']') + 1) : host.replaceFirst(":\\d+$", "");
    return h.equals("localhost") || h.equals("127.0.0.1") || h.equals("[::1]") || h.endsWith(".localhost");
  }

  /**
   * A browser names the page a request came from: refuse WebSockets and POSTs from any page but this server's (its
   * Host, the forwarded host and scheme from a trusted proxy, or `--public-origin`) and the `--allow-origin` ones.
   */
  private boolean originAllowed(Http.Request r) {
    String origin = r.header("origin");
    if (origin == null) return true;  // not a browser (curl, scripts): nothing to forge
    String o = origin.toLowerCase(Locale.ROOT);
    if (o.equals(publicOrigin)) return true;
    String fwHost = r.header(PROXIED);
    if (fwHost != null) {
      String proto = first(r.header("x-forwarded-proto"));
      // In the browser's form, as Origin is sent: X-Forwarded-Host app.example.com:443 over https is https://app.example.com.
      String forwarded = origin((proto == null ? "http" : proto.toLowerCase(Locale.ROOT)) + "://" + fwHost);
      if (forwarded != null && o.equals(forwarded)) return true;
      // Through a proxy, the upstream Host (127.0.0.1:8080) is not the page's origin: only the forwarded one, the
      // public one and the allowed ones are.
      return allowedOrigins.contains(o);
    }
    String host = r.header("host");
    // This server's own page: compared in the browser's form (a client may send Host localhost:80 for localhost).
    if (host != null && (o.equals(origin("http://" + host)) || o.equals(origin("https://" + host)))) return true;
    return allowedOrigins.contains(o);
  }

  /** Set on a request a trusted loopback proxy forwarded: the browser's host, from X-Forwarded-Host. */
  private static final String PROXIED = "x-apksim-forwarded-host";

  /**
   * `--trust-proxy`: a request from a loopback peer that carries X-Forwarded-Host came through a proxy beside serve.
   * Its forwarded host is what the browser addressed (Origin is checked against it), and the loopback Host check does
   * not apply. From any other peer the headers are ignored, so a remote client cannot claim them; a header of that name
   * sent by anyone is dropped first.
   */
  private Http.Request forwarded(Http.Request r, Socket s) {
    r.headers().remove(PROXIED);
    if (!trustProxy || !s.getInetAddress().isLoopbackAddress()) return r;
    String host = first(r.header("x-forwarded-host"));
    if (host == null || host.isEmpty() || !host.matches("[A-Za-z0-9.:\\[\\]-]{1,255}")) return r;
    r.headers().put(PROXIED, host);
    return r;
  }

  /** The first of a comma-separated header's values (a chain of proxies appends theirs). */
  private static String first(String v) {
    if (v == null) return null;
    int comma = v.indexOf(',');
    return (comma < 0 ? v : v.substring(0, comma)).strip();
  }

  /**
   * `--base-path`: the request with the prefix taken off its path, or null when it was answered here (outside the
   * prefix: 404; the prefix alone: a redirect to it with a slash, which the page's relative URLs need). A proxy that
   * strips the prefix itself works too: a request without it is taken as is.
   */
  private Http.Request underBase(Http.Request r, OutputStream out) throws IOException {
    if (basePath.isEmpty()) return r;
    String p = r.path();
    if (p.equals(basePath)) {
      Http.respond(out, 302, "text/plain", new byte[0], "Location: " + basePath + "/" + (r.query().isEmpty() ? "" : "?" + Http.query(r.query())));
      return null;
    }
    if (p.startsWith(basePath + "/")) {
      return new Http.Request(r.method(), p.substring(basePath.length()), r.query(), r.headers(), r.body());
    }
    return r;
  }

  private boolean authorized(Http.Request r) {
    if (token == null) return true;
    String auth = r.header("authorization");
    if (auth != null && auth.startsWith("Bearer ") && tokenMatches(auth.substring(7).strip())) return true;
    String cookie = r.cookie("apksim_token");
    if (cookie != null && tokenMatches(cookie)) return true;
    // An embedded page's own requests (embed=1 keeps the token out of cookies: see route).
    return tokenMatches(r.param("token"));
  }

  private boolean tokenMatches(String given) {
    return token != null && given != null
        && MessageDigest.isEqual(token.getBytes(StandardCharsets.UTF_8), given.getBytes(StandardCharsets.UTF_8));
  }

  // ---------------------------------------------------------------- memory

  /** Resident memory of a process in MB (Linux: /proc; macOS: ps), or -1. */
  static int rssMb(long pid) {
    if (pid <= 0) return -1;
    try {
      Path status = Path.of("/proc/" + pid + "/status");
      if (Files.exists(status)) {
        for (String line : Files.readAllLines(status)) {
          if (line.startsWith("VmRSS:")) return (int) (Long.parseLong(line.replaceAll("\\D", "")) >> 10);
        }
        return -1;
      }
      Process p = new ProcessBuilder("ps", "-o", "rss=", "-p", String.valueOf(pid)).redirectErrorStream(true).start();
      String out = new String(p.getInputStream().readAllBytes(), StandardCharsets.US_ASCII).strip();
      p.waitFor(2, TimeUnit.SECONDS);
      return out.isEmpty() ? -1 : (int) (Long.parseLong(out) >> 10);
    } catch (IOException | InterruptedException | NumberFormatException e) {
      return -1;
    }
  }
}
