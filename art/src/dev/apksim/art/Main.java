package dev.apksim.art;

import java.io.*;
import java.nio.file.*;
import java.util.concurrent.TimeUnit;

/** Entry point of the optional standalone interpreter. Host JNI requires explicit consent. */
public final class Main {
  private Path apk, token, shot, testApk, bundlesDir, coverageDir, testOutputs;
  private String apkSpec;
  private final java.util.List<Path> peers = new java.util.ArrayList<>();
  private boolean bundlesAll, testWorker, pooled;
  private boolean waiting; // a standby's own launch
  private int bundlesMax = 50;
  private final java.util.List<java.util.regex.Pattern> bundlesRedact = new java.util.ArrayList<>();
  private java.util.List<String> reproArgs = java.util.List.of();
  private String slots, location, clockSpec, timezone;
  private Path recording, recordFile;
  private boolean networkInspect, networkLoose, networkReplayMark = true, networkReplayTiming;
  private int networkInspectRules = 32;
  private String networkRedact, networkMatch, networkUnmatched, networkIgnoreHeader, networkIgnoreQuery;
  private Boolean wifiOpt, cellularOpt;
  private Integer wifiSignalOpt;
  private final java.util.Map<String, String> downloadHeaders = new java.util.LinkedHashMap<>();
  private Path headerFile;
  private boolean downloadNetrc;
  private Path movieDir;
  private String movieMode, movieFormat;
  private int movieWidth = 1280, movieHeight = 720, movieFps = 15;
  private boolean movieOptions;
  private boolean bluetooth = true, declaredProcesses, noActivity, child;
  private final java.util.List<String> health = new java.util.ArrayList<>();
  private final java.util.List<String> peripherals = new java.util.ArrayList<>();
  private final java.util.List<String> peripheralArgs = new java.util.ArrayList<>();
  private String serial, biometrics, camera = "off", cameraSizes, mic = "off", audio = "on";
  private boolean explicitFontScale, explicitAnimScale;
  private final java.util.List<String> settings = new java.util.ArrayList<>();
  private final java.util.List<String> build = new java.util.ArrayList<>();
  private final java.util.List<String> props = new java.util.ArrayList<>();
  private final java.util.List<String> sysfs = new java.util.ArrayList<>();
  private ArtFold.State foldState = ArtFold.State.OPEN;
  private Boolean statusBar;
  private String navBar, skin, deviceKind, windowMode = "canvas";
  private Integer windowX;
  private boolean floatOnTop, explicitDevice;
  private Display activeWindow;
  private DeviceIdentity identity;
  private final java.util.List<String> features = new java.util.ArrayList<>();
  private final java.util.List<String> sensors = new java.util.ArrayList<>();
  private final java.util.List<String> broadcasts = new java.util.ArrayList<>();
  private final java.util.List<String> networkHosts = new java.util.ArrayList<>();
  private final java.util.List<String> skipLibraries = new java.util.ArrayList<>();
  private String networkTrust;
  private boolean fresh, soft, nativeWebView, onlineWebView, noRelaunch, listening;
  private Connectivity.Profile profile = Connectivity.Profile.ONLINE;
  private int nightMode = 1;
  private float fontScale = 1, animScale = 1;
  private final java.util.List<String> dataFiles = new java.util.ArrayList<>(), sdcardFiles = new java.util.ArrayList<>();
  private int adbPort = -1;
  private String exitTag = "";
  private final java.util.Set<Path> faces = new java.util.HashSet<>();
  private final java.util.List<Path> plugins = new java.util.ArrayList<>();
  private final java.util.Map<String, String> arguments = new java.util.LinkedHashMap<>();
  private final java.util.Map<String, Object> launchFlags = new java.util.HashMap<>();
  private String permissions = "ask";
  private String activity, device = "phone", locale = "en-US", watchfaceApk;
  private int port = -1, timeout, anrTimeout = 5, maxFps = 120;
  private final Vm[] running = new Vm[1];
  private boolean gles = true, moveSharedData;
  private boolean gapsFail;
  private Gpu.Renderer renderer = Gpu.Renderer.AUTO;
  private boolean once, headless, quit, allowNative, noNative, translateArm, noNetwork, snapshot, realtimeClock, debug, traceSamples, launcher;
  private GuestNatives.Mode nativeMode;
  private Path traceFile, restoreCheckpoint;
  private String preciseWaits;
  private final java.util.Set<String> uiInspect = new java.util.LinkedHashSet<>();
  private final ArtRecorder.Config recConfig = new ArtRecorder.Config();

  private static int number(String text, int max) {
    int n = Integer.parseInt(text);
    if (n < 1 || n > max) throw new IllegalArgumentException("expected 1-" + max + ", got " + text);
    return n;
  }

  private static String[] expandProfiles(String[] raw) {
    boolean hasProfile = false;
    for (String a : raw) if (a.equals("--device-profile")) { hasProfile = true; break; }
    if (!hasProfile) return raw;
    boolean envSkipDevice = System.getenv("APKSIM_PROFILE_NO_DEVICE") != null && !System.getenv("APKSIM_PROFILE_NO_DEVICE").isEmpty();
    var out = new java.util.ArrayList<String>(raw.length + 16);
    for (int i = 0; i < raw.length; i++) {
      if (raw[i].equals("--device-profile")) {
        if (++i == raw.length) throw new IllegalArgumentException("missing value for --device-profile");
        out.addAll(ArtDeviceProfile.expand(Path.of(raw[i]).toAbsolutePath(), envSkipDevice && i == 1));
      } else {
        out.add(raw[i]);
      }
    }
    return out.toArray(new String[0]);
  }

  void parse(String[] rawArgs) {
    String[] args = expandProfiles(rawArgs);
    // The launcher has expanded defaults. Replaying them a second time could change the test or turn an
    // ignored, saved --no-sandbox into an explicit opt-out. Keep option values verbatim, even lookalikes.
    var replayArgs = new java.util.ArrayList<String>();
    replayArgs.addAll(java.util.List.of("--no-defaults", "--engine", "art"));
    String engine = "art";
    for (int i = 0; i < args.length; i++) {
      int first = i;
      String arg = args[i];
      if (arg.equals("--headless")) headless = true;
      else if (arg.equals("--float-on-top")) floatOnTop = true;
      else if (arg.equals("--experimental-gms-location") || arg.equals("--experimental-gms-wearable")) {
        String pilot = arg.endsWith("location") ? "fused" : "wearable";
        try {
          Path jar = Path.of(Main.class.getProtectionDomain().getCodeSource().getLocation().toURI());
          plugins.add(jar.resolveSibling("experimental").resolve("portable-" + pilot + ".jar"));
        } catch (java.net.URISyntaxException e) {
          throw new IllegalArgumentException("cannot locate portable pilot", e);
        }
      }
      else if (arg.equals("--exit-after-first-frame")) once = true;
      else if (arg.equals("--snapshot")) {
        snapshot = true;
        if (i + 1 < args.length - 1 && !args[i + 1].startsWith("-")) {
          shot = Path.of(args[++i]).toAbsolutePath();
          once = true;
        }
      }
      else if (arg.equals("--realtime-clock")) realtimeClock = true;
      else if (arg.equals("--trace-samples")) traceSamples = true;
      else if (arg.equals("--translate-arm64")) translateArm = true;
      // Nothing to move: translated code runs from guest memory, never from a page the Mac maps, so data may share its page.
      else if (arg.equals("--move-shared-data")) moveSharedData = true;
      else if (arg.equals("--gaps-fail")) gapsFail = true; // a test run's to its processes
      else if (arg.equals("--allow-native")) allowNative = true;
      else if (arg.equals("--no-native")) noNative = true;
      else if (arg.equals("--no-network")) noNetwork = true;
      else if (arg.equals("--network-inspect")) networkInspect = true;
      else if (arg.equals("--no-network-inspect")) networkInspect = false;
      else if (arg.equals("--network-loose")) networkLoose = true;
      else if (arg.equals("--netrc")) downloadNetrc = true;
      else if (arg.equals("--soft-keyboard")) soft = true;
      else if (arg.equals("--fresh")) fresh = true;
      else if (arg.equals("--test-worker")) testWorker = true;
      else if (arg.equals("--pooled")) pooled = true;
      else if (arg.equals("--no-activity")) noActivity = true;
      else if (arg.equals("--launcher")) launcher = true;
      else if (arg.equals("--no-relaunch-on-exit")) noRelaunch = true;
      else if (arg.equals("--no-defaults")) {
        // Handled by launcher or no-op in standalone ART.
      } else if (arg.equals("--no-autofill")) {
        // ART has no host autofill.
      } else if (arg.equals("--no-sandbox")) {
        if (Boolean.getBoolean("apksim.sandbox")) continue;
      } else if (!arg.startsWith("-")) {
        if (i != args.length - 1) throw new IllegalArgumentException("put options before the single APK");
        apkSpec = arg;
        apk = ArtDownloader.isUrl(arg) ? null : Path.of(arg).toAbsolutePath(); // java.io ignores user.dir, which the Mac sandbox needs
      } else {
        if (++i == args.length) throw new IllegalArgumentException("missing value for " + arg);
        String value = args[i];
        switch (arg) {
          case "--engine" -> engine = value;
          case "--jvm" -> {
            // instrument.py needs to distinguish runner results from a test's own sendStatus, and coverage may name packages.
            if (value.equals("-Dapksim.runnerStatusOnly=true")) {
              System.setProperty("apksim.runnerStatusOnly", "true");
            } else if (value.equals("-Dapksim.exitMarks=true")) {
              System.setProperty("apksim.exitMarks", "true");
            } else if (value.matches("-Dapksim\\.exitTag=[0-9a-f]{32}") && exitTag.isEmpty()) {
              exitTag = value.substring("-Dapksim.exitTag=".length()) + " ";
            } else if (value.equals("-Dapksim.deps=true")) {
              System.setProperty("apksim.deps", "true");
            } else if (value.startsWith("-Dapksim.deps.packages=")) {
              System.setProperty("apksim.deps.packages", value.substring("-Dapksim.deps.packages=".length()));
            } else if (value.startsWith("-Dapksim.tileHost=")) {
              System.setProperty("apksim.tileHost", value.substring("-Dapksim.tileHost=".length()));
            } else {
              throw new IllegalArgumentException("ART does not support arbitrary --jvm options");
            }
          }
          case "--es" -> {
            if (value.isEmpty() || ++i == args.length) throw new IllegalArgumentException("expected --es KEY STRING");
            launchFlags.put(value, args[i]);
          }
          case "--ez" -> {
            if (value.isEmpty() || ++i == args.length ||
                !(args[i].equalsIgnoreCase("true") || args[i].equalsIgnoreCase("false")))
              throw new IllegalArgumentException("expected --ez KEY true|false");
            launchFlags.put(value, Boolean.valueOf(args[i]));
          }
          case "--data-slots" -> slots = value;
          case "--data-file" -> dataFiles.add(value);
          case "--sdcard-file" -> sdcardFiles.add(value);
          case "--webview" -> {
            if (!value.equals("offline") && !value.equals("on")) throw new IllegalArgumentException("--webview takes offline or on");
            onlineWebView = value.equals("on");
            nativeWebView = true;
          }
          case "--network-host" -> networkHosts.add(value);
          case "--network-trust" -> networkTrust = value.startsWith("inline:") ? value : Path.of(value).toAbsolutePath().toString();
          case "--network-inspect-rules" -> networkInspectRules = number(value, 256);
          case "--network-redact" -> networkRedact = networkRedact == null ? value : networkRedact + "," + value;
          case "--network-match" -> networkMatch = value;
          case "--network-unmatched" -> {
            if (!value.equals("fail") && !value.equals("respond") && !(value.startsWith("fetch:") && value.length() > 6))
              throw new IllegalArgumentException("--network-unmatched takes fail, respond or fetch:OUT");
            networkUnmatched = value;
          }
          case "--network-ignore-header" -> networkIgnoreHeader = networkIgnoreHeader == null ? value : networkIgnoreHeader + "," + value;
          case "--network-ignore-query" -> networkIgnoreQuery = networkIgnoreQuery == null ? value : networkIgnoreQuery + "," + value;
          case "--network-replay-mark" -> networkReplayMark = switch (value) {
            case "on" -> true;
            case "off" -> false;
            default -> throw new IllegalArgumentException("--network-replay-mark takes on or off");
          };
          case "--network-replay-timing" -> networkReplayTiming = switch (value) {
            case "none" -> false;
            case "recorded" -> true;
            default -> throw new IllegalArgumentException("--network-replay-timing takes none or recorded");
          };
          case "--wifi" -> wifiOpt = switch (value) {
            case "on" -> true;
            case "off" -> false;
            default -> throw new IllegalArgumentException("--wifi takes on or off");
          };
          case "--cellular" -> cellularOpt = switch (value) {
            case "on" -> true;
            case "off" -> false;
            default -> throw new IllegalArgumentException("--cellular takes on or off");
          };
          case "--wifi-signal" -> wifiSignalOpt = Connectivity.Profile.parseSignal(value);
          case "--header" -> ArtDownloader.parseHeader(value, downloadHeaders);
          case "--header-file" -> headerFile = Path.of(value).toAbsolutePath();
          case "--watchface-apk" -> {
            Path face = Path.of(value).toAbsolutePath().normalize();
            faces.add(face);
            watchfaceApk = face.toString();
          }
          case "--plugin" -> plugins.add(Path.of(value).toAbsolutePath());
          case "--adb" -> adbPort = value.equals("auto") ? 0 : number(value, 65535);
          case "--instrument" -> {
            if (testApk != null) throw new IllegalArgumentException("expected just one --instrument TEST.apk");
            testApk = Standby.testApk(value);
          }
          case "--bundles" -> bundlesDir = Path.of(value).toAbsolutePath();
          case "--bundles-on" -> bundlesAll = switch (value) {
            case "failed" -> false;
            case "all" -> true;
            default -> throw new IllegalArgumentException("--bundles-on takes failed or all");
          };
          case "--bundles-max" -> {
            bundlesMax = Integer.parseInt(value);
            if (bundlesMax < 0) throw new IllegalArgumentException("--bundles-max needs a nonnegative count");
          }
          case "--bundles-redact" -> {
            try { bundlesRedact.add(java.util.regex.Pattern.compile(value)); }
            catch (java.util.regex.PatternSyntaxException e) { throw new IllegalArgumentException("--bundles-redact: " + e.getMessage()); }
          }
          case "--record" -> {
            if (!value.equals("failed") && !value.equals("all")) throw new IllegalArgumentException("--record takes failed or all");
            movieMode = value;
          }
          case "--record-dir" -> movieDir = Path.of(value).toAbsolutePath();
          case "--record-size" -> {
            if (!value.matches("[0-9]+x[0-9]+")) throw new IllegalArgumentException("--record-size needs WxH");
            movieOptions = true;
            movieWidth = number(value.substring(0, value.indexOf('x')), 4096);
            movieHeight = number(value.substring(value.indexOf('x') + 1), 4096);
          }
          case "--record-fps" -> { movieOptions = true; movieFps = number(value, 30); }
          case "--record-format" -> {
            if (!value.equals("avi") && !value.equals("mp4")) throw new IllegalArgumentException("--record-format takes avi or mp4");
            movieFormat = value;
          }
          case "--coverage" -> coverageDir = Path.of(value).toAbsolutePath();
          case "--test-outputs" -> testOutputs = Path.of(value).toAbsolutePath();
          case "-e" -> {
            if (value.isBlank() || ++i == args.length) throw new IllegalArgumentException("expected -e KEY VALUE");
            arguments.put(value, args[i]);
          }
          case "--activity" -> activity = value;
          case "--permissions" -> {
            if (!java.util.Set.of("ask", "screen", "grant", "deny").contains(value))
              throw new IllegalArgumentException("--permissions takes ask, screen, grant or deny");
            permissions = value;
          }
          case "--appearance" -> nightMode = DisplayControls.appearance(value);
          case "--font-scale" -> { fontScale = DisplayControls.scale(value); explicitFontScale = true; }
          case "--setting" -> { DeviceSettings.validateSetting(value); settings.add(value); }
          case "--location" -> location = value;
          case "--biometrics" -> {
            if (!value.equals("enrolled") && !value.equals("auto")) throw new IllegalArgumentException("--biometrics takes enrolled or auto");
            biometrics = value;
          }
          case "--bluetooth" -> bluetooth = switch (value) {
            case "on" -> true;
            case "off" -> false;
            default -> throw new IllegalArgumentException("--bluetooth takes on or off");
          };
          case "--ble" -> {
            peripherals.add(BlePeripheralInput.launch(value));
            peripheralArgs.add(value); // Do not put the contents of a file on a child command line.
          }
          case "--health" -> {
            if (!value.equals("week") && !value.stripLeading().startsWith("{") && !value.stripLeading().startsWith("["))
              throw new IllegalArgumentException("ART --health takes week or inline JSON");
            health.add(value);
          }
          case "--network" -> {
            if ((!value.equals("replay") && !value.equals("record")) || ++i == args.length || recording != null || recordFile != null)
              throw new IllegalArgumentException("expected at most one --network record FILE or --network replay FILE");
            Path path = Path.of(args[i]).toAbsolutePath();
            if (value.equals("replay")) recording = path;
            else recordFile = path;
          }
          case "--network-replay" -> {
            if (recording != null || recordFile != null)
              throw new IllegalArgumentException("expected at most one --network record|replay FILE");
            recording = Path.of(value).toAbsolutePath();
          }
          case "--network-record" -> {
            if (recording != null || recordFile != null)
              throw new IllegalArgumentException("expected at most one --network record|replay FILE");
            recordFile = Path.of(value).toAbsolutePath();
          }
          case "--network-profile" -> profile = Connectivity.Profile.parse(value);
          case "--camera" -> camera = value;
          case "--camera-sizes" -> cameraSizes = value;
          case "--mic" -> mic = value;
          case "--audio" -> {
            if (!value.equals("on") && !value.equals("mute") && !value.equals("off"))
              throw new IllegalArgumentException("--audio takes on, mute or off");
            audio = value;
          }
          case "--feature" -> features.add(value);
          case "--skip-library" -> {
            if (value.isBlank()) throw new IllegalArgumentException("--skip-library takes NAME");
            skipLibraries.add(value);
          }
          case "--build" -> build.add(value);
          case "--prop" -> { ArtProps.parse(value); props.add(value); }
          case "--sysfs" -> { ArtSysfs.validateSpec(value); sysfs.add(value); }
          case "--fold" -> foldState = ArtFold.parseLaunch(value);
          case "--status-bar" -> statusBar = ArtSystemBars.parseStatus(value);
          case "--nav-bar" -> navBar = ArtSystemBars.parseNav(value);
          case "--skin" -> skin = value;
          case "--device-kind" -> {
            if (!java.util.Set.of("phone", "foldable", "tablet", "desktop", "tv", "watch").contains(value))
              throw new IllegalArgumentException("--device-kind takes phone, foldable, tablet, desktop, tv or watch");
            deviceKind = value;
          }
          case "--window" -> windowMode = Display.Options.validateMode(value);
          case "--window-x" -> {
            try { windowX = Integer.parseInt(value); }
            catch (NumberFormatException e) { throw new IllegalArgumentException("--window-x takes an integer"); }
          }
          case "--serial" -> serial = value;
          case "--sensor" -> {
            if (!value.matches("[a-z-]+=[^\\s=]+")) throw new IllegalArgumentException("--sensor takes NAME=VALUE");
            sensors.add(value.replace('=', ' ').replace(':', ' '));
          }
          case "--locale" -> locale = value;
          case "--timezone" -> timezone = value;
          case "--clock" -> clockSpec = value;
          case "--anim-scale" -> { animScale = Float.parseFloat(value); explicitAnimScale = true; }
          case "--broadcast" -> broadcasts.add(value);
          case "--peer" -> {
            if (peers.size() >= 32 || !value.endsWith(".apk") || value.contains("\n") || value.contains("\r"))
              throw new IllegalArgumentException("--peer takes up to 32 local APKs");
            peers.add(Path.of(value).toAbsolutePath());
          }
          case "--processes" -> {
            if (!value.equals("one") && !value.equals("declared"))
              throw new IllegalArgumentException("--processes takes one or declared");
            declaredProcesses = value.equals("declared");
          }
          case "--process" -> {
            if (!value.equals("-")) throw new IllegalArgumentException("ART child processes read their settings from stdin");
            child = true;
            noActivity = true;
            headless = true;
          }
          case "--device" -> { device = value; explicitDevice = true; }
          case "--control" -> port = value.equals("auto") ? 0 : number(value, 65535);
          case "--control-token-file" -> token = Path.of(value).toAbsolutePath();
          case "--timeout" -> timeout = number(value, 2592000);
          case "--anr-timeout" -> {
            int n = Integer.parseInt(value);
            if (n < 0 || n > 3600) throw new IllegalArgumentException("--anr-timeout takes 0-3600");
            anrTimeout = n;
          }
          case "--debug" -> {
            if (value.isBlank()) throw new IllegalArgumentException("--debug takes PORT or HOST:PORT");
            debug = true;
            anrTimeout = 0;
          }
          case "--precise-waits" -> {
            if (!java.util.Set.of("on", "off", "auto").contains(value))
              throw new IllegalArgumentException("--precise-waits takes on, off or auto");
            preciseWaits = value;
          }
          case "--max-fps" -> maxFps = number(value, 120);
          case "--gles" -> gles = switch (value) {
            case "on" -> true;
            case "off" -> false;
            default -> throw new IllegalArgumentException("--gles takes on or off");
          };
          case "--renderer" -> renderer = switch (value) {
            case "auto" -> Gpu.Renderer.AUTO;
            case "metal" -> Gpu.Renderer.METAL;
            case "software" -> Gpu.Renderer.SOFTWARE;
            default -> throw new IllegalArgumentException("--renderer takes auto, metal or software");
          };
          case "--shot" -> shot = Path.of(value).toAbsolutePath();
          case "--trace" -> traceFile = Path.of(value).toAbsolutePath();
          case "--rec" -> {
            if (!ArtRecorder.parseChannels(value, recConfig.channels))
              throw new IllegalArgumentException("--rec takes off, all, or comma-separated input,logcat,net,db,db+values,screen");
          }
          case "--rec-window" -> recConfig.windowSec = number(value, 3600);
          case "--rec-checkpoint" -> {
            int n = Integer.parseInt(value);
            if (n < 0 || n > 3600) throw new IllegalArgumentException("--rec-checkpoint takes 0-3600");
            recConfig.checkpointSec = n;
          }
          case "--rec-crash-dir" -> recConfig.crashDir = Path.of(value).toAbsolutePath();
          case "--rec-crash-id" -> {
            if (value.isBlank() || value.contains("/") || value.contains("\\") || value.contains(".."))
              throw new IllegalArgumentException("--rec-crash-id must be a plain file name");
            recConfig.crashId = value;
          }
          case "--restore-checkpoint" -> {
            if (restoreCheckpoint != null) throw new IllegalArgumentException("expected at most one --restore-checkpoint FILE");
            restoreCheckpoint = Standby.path(value).toAbsolutePath();
          }
          case "--ui-inspect" -> {
            for (String tok : value.split(",")) {
              String t = tok.trim();
              if (t.isEmpty()) continue;
              if (!java.util.Set.of("names", "recompositions", "attributes").contains(t))
                throw new IllegalArgumentException("--ui-inspect takes names, recompositions, attributes");
              uiInspect.add(t);
            }
            if (uiInspect.isEmpty()) throw new IllegalArgumentException("--ui-inspect takes names, recompositions, attributes");
          }
          default -> throw new IllegalArgumentException(arg + ": not supported by the art engine");
        }
      }
      // Keep or discard the whole parsed option, never an option-shaped value in isolation.
      if (switch (arg) {
        case "--engine", "--no-defaults", "--test-worker", "--pooled", "--coverage",
             "--bundles", "--bundles-on", "--bundles-max", "--bundles-redact",
             "--rec", "--rec-window", "--rec-checkpoint", "--rec-crash-dir", "--rec-crash-id",
             "--restore-checkpoint", "--trace", "--trace-samples" -> true;
        case "--record", "--record-dir", "--record-size", "--record-fps", "--record-format" -> true;
        case "--jvm" -> {
          if (args[first + 1].contains("jdwp")) { debug = true; anrTimeout = 0; }
          yield args[first + 1].startsWith("-Dapksim.exitTag=");
        }
        case "-e" -> switch (args[first + 1]) {
          case "class", "notClass", "package", "notPackage", "numShards", "shardIndex", "log" -> true;
          default -> false;
        };
        default -> false;
      }) continue;
      if (arg.equals("--header")) {
        String raw = args[first + 1];
        int colon = raw.indexOf(':');
        replayArgs.add("--header");
        replayArgs.add(colon > 0 ? raw.substring(0, colon) + ": REDACTED" : "REDACTED");
      } else if (arg.equals("--header-file")) {
        replayArgs.add("--header-file");
        replayArgs.add("REDACTED");
      } else {
        for (int j = first; j <= i; j++) replayArgs.add(args[j]);
      }
    }
    reproArgs = java.util.List.copyOf(replayArgs);
    identity = new DeviceIdentity(features, build, serial, biometrics, new Camera.Options(camera, cameraSizes),
        new Microphone.Options(mic), audio, props);
    if (!engine.equals("art")) throw new IllegalArgumentException("expected --engine art");
    if (noNative && (allowNative || translateArm)) throw new IllegalArgumentException("--no-native cannot be combined with " + (allowNative ? "--allow-native" : "--translate-arm64"));
    if (wifiOpt != null || cellularOpt != null || wifiSignalOpt != null) {
      boolean w = wifiOpt != null ? wifiOpt : profile.initial().wifi();
      boolean c = cellularOpt != null ? cellularOpt : profile.initial().mobile();
      int sig = wifiSignalOpt != null ? wifiSignalOpt : profile.initial().signal();
      profile = profile.withRadios(w, c, sig);
    }
    if (noNetwork) profile = profile.blockedLaunch(testApk == null ? null : System.getProperty(AdbTests.RADIO_PROPERTY));
    buildMatchConfig(); // validate --network-match / --network-redact early
    if (networkUnmatched != null && networkUnmatched.startsWith("fetch:")) {
      if (recording == null) throw new IllegalArgumentException("--network-unmatched fetch: requires --network replay FILE");
      Path out = Path.of(networkUnmatched.substring(6)).toAbsolutePath().normalize();
      if (out.equals(recording.toAbsolutePath().normalize()))
        throw new IllegalArgumentException("--network-unmatched fetch: output must differ from replay file");
    }
    if (recording != null && allowNative && !translateArm)
      throw new IllegalArgumentException("--network replay cannot control host native code");
    if (allowNative && noNetwork && !translateArm && !Boolean.getBoolean("apksim.sandbox"))
      throw new IllegalArgumentException("--allow-native grants host access and cannot enforce --no-network outside the Mac sandbox");
    if (apkSpec == null || (!ArtDownloader.isUrl(apkSpec) && (apk == null || !Files.isRegularFile(apk) && !Files.isDirectory(apk))))
      throw new IllegalArgumentException("expected a local APK, got " + apkSpec);
    if (!arguments.isEmpty() && testApk == null) throw new IllegalArgumentException("-e needs --instrument TEST.apk");
    if ((bundlesDir != null || coverageDir != null || testOutputs != null || testWorker || pooled || realtimeClock || preciseWaits != null) && testApk == null)
      throw new IllegalArgumentException("--bundles, --coverage, --test-outputs, --test-worker, --pooled, --realtime-clock and --precise-waits need --instrument TEST.apk");
    if (movieMode != null || movieDir != null || movieOptions || movieFormat != null) {
      if (testApk == null || movieMode == null || movieDir == null)
        throw new IllegalArgumentException("test movies need --instrument TEST.apk --record failed|all --record-dir DIR");
      if ("mp4".equals(movieFormat)) System.err.println("[apksim] ART has no H.264 encoder, recording AVI instead");
    }
    if (testWorker && pooled) throw new IllegalArgumentException("--test-worker and --pooled cannot be combined");
    if (!peers.isEmpty() && (declaredProcesses || child || testApk != null))
      throw new IllegalArgumentException("--peer requires one process per app and no --instrument");
    if (noActivity && (activity != null || !launchFlags.isEmpty() || shot != null || once || testApk != null))
      throw new IllegalArgumentException("--no-activity cannot be combined with --activity, --ez, --es, --shot, --exit-after-first-frame or --instrument");
    if (noActivity) headless = true;
    if (testApk != null && slots != null)
      throw new IllegalArgumentException("ART test instances use isolated data, without persistent slots");
    if (testApk != null && child)
      throw new IllegalArgumentException("a child process cannot run --instrument");
    if (testApk != null && (!Files.isRegularFile(testApk) || port >= 0 || adbPort >= 0 || shot != null ||
        activity != null || once || !launchFlags.isEmpty()))
      throw new IllegalArgumentException("--instrument needs a local test APK and cannot be combined with interactive or first-frame options");
    if (traceSamples && traceFile == null)
      throw new IllegalArgumentException("--trace-samples requires --trace FILE");
    if (token != null && adbPort >= 0) throw new IllegalArgumentException("--adb cannot enforce --control-token-file");
    if (token != null && port < 0) throw new IllegalArgumentException("--control-token-file needs --control");
    if (restoreCheckpoint != null) {
      if (testApk != null) throw new IllegalArgumentException("--restore-checkpoint cannot be combined with --instrument");
      if (ArtDownloader.isUrl(apkSpec)) throw new IllegalArgumentException("--restore-checkpoint requires a local APK");
      if (noActivity || activity != null || !launchFlags.isEmpty() || launcher || watchfaceApk != null)
        throw new IllegalArgumentException("--restore-checkpoint restores the saved activity stack and cannot be combined with --activity, --no-activity, --es, --ez, --launcher or --watchface-apk");
      if (slots != null || fresh || !dataFiles.isEmpty() || !sdcardFiles.isEmpty() || !settings.isEmpty())
        throw new IllegalArgumentException("--restore-checkpoint uses isolated checkpoint data and cannot be combined with --data-slots, --fresh, --data-file, --sdcard-file or --setting");
      if (declaredProcesses || child || !peers.isEmpty())
        throw new IllegalArgumentException("--restore-checkpoint does not support multi-process or --peer launches");
      if (!Files.isRegularFile(restoreCheckpoint))
        throw new IllegalArgumentException("no checkpoint at " + restoreCheckpoint);
    }
  }

  private dev.apksim.net.HarFile.MatchConfig buildMatchConfig() {
    java.util.Set<String> fields = dev.apksim.net.HarFile.MatchConfig.DEFAULT.fields();
    if (networkMatch != null) {
      java.util.Set<String> parsed = new java.util.LinkedHashSet<>();
      for (String raw : networkMatch.split(",")) {
        String s = raw.trim().toLowerCase(java.util.Locale.ROOT);
        if (s.isEmpty()) continue;
        if (!java.util.Set.of("method", "url", "body", "headers").contains(s))
          throw new IllegalArgumentException("--network-match takes method,url,body,headers");
        parsed.add(s);
      }
      if (parsed.isEmpty()) throw new IllegalArgumentException("--network-match cannot be empty");
      fields = java.util.Set.copyOf(parsed);
    }
    return new dev.apksim.net.HarFile.MatchConfig(
        fields,
        dev.apksim.net.HarFile.MatchConfig.parseNames(networkIgnoreQuery),
        dev.apksim.net.HarFile.MatchConfig.parseListLower(networkIgnoreHeader),
        dev.apksim.net.HarFile.MatchConfig.parseRedact(networkRedact),
        networkLoose, networkReplayMark, networkReplayTiming);
  }

  private HarReplay.UnmatchedPolicy unmatchedPolicy() {
    if (networkUnmatched == null || networkUnmatched.equals("fail")) return HarReplay.UnmatchedPolicy.FAIL;
    if (networkUnmatched.equals("respond")) return HarReplay.UnmatchedPolicy.RESPOND;
    if (networkUnmatched.startsWith("fetch:")) return HarReplay.UnmatchedPolicy.FETCH;
    throw new IllegalArgumentException("--network-unmatched takes fail, respond or fetch:OUT");
  }

  private Path unmatchedFetchOut() {
    return networkUnmatched != null && networkUnmatched.startsWith("fetch:")
        ? Path.of(networkUnmatched.substring(6)).toAbsolutePath() : null;
  }

  private HarReplay loadReplay(dev.apksim.net.HarFile.MatchConfig config) throws IOException {
    return recording == null ? null : HarReplay.load(recording, config, unmatchedPolicy(), unmatchedFetchOut());
  }

  /** The same initial display and private files for a launch or for each fresh instrumentation VM. */
  record Environment(boolean soft, int nightMode, float fontScale, String location, java.util.List<String> sensors,
                     java.util.List<String> data, java.util.List<String> sdcard, boolean bluetooth,
                     java.util.List<String> peripherals, java.util.List<String> health, HarReplay replay, String clock, String timezone,
                     float animScale, java.util.List<String> broadcasts, int maxFps, DeviceIdentity identity,
                     java.util.List<String> settings, boolean explicitFontScale, boolean explicitAnimScale,
                     java.util.List<String> networkHosts, String networkTrust,
                     Path recordFile, dev.apksim.net.HarFile.MatchConfig matchConfig, boolean networkInspect, int networkInspectRules,
                     ArtFold.State foldState, Boolean statusBar, String navBar, java.util.List<String> sysfs,
                     String skin, boolean explicitDevice, String deviceKind, ArtRecorder.Config rec,
                     java.util.List<String> skipLibraries, boolean realtimeClock, boolean gles) {
    Environment(boolean soft, int nightMode, float fontScale, String location, java.util.List<String> sensors,
                java.util.List<String> data, java.util.List<String> sdcard) {
      this(soft, nightMode, fontScale, location, sensors, data, sdcard, true, java.util.List.of(), java.util.List.of(), null, null, null, 1, java.util.List.of(), 120, DeviceIdentity.DEFAULT, java.util.List.of(), false, false, java.util.List.of(), null, null, dev.apksim.net.HarFile.MatchConfig.DEFAULT, false, 32, ArtFold.State.OPEN, null, null, java.util.List.of(), null, false, null, null, java.util.List.of(), false, true);
    }

    Environment(boolean soft, int nightMode, float fontScale, String location, java.util.List<String> sensors,
                java.util.List<String> data, java.util.List<String> sdcard, boolean bluetooth,
                java.util.List<String> peripherals, java.util.List<String> health, HarReplay replay, String clock, String timezone,
                float animScale, java.util.List<String> broadcasts, int maxFps, DeviceIdentity identity,
                java.util.List<String> settings, boolean explicitFontScale, boolean explicitAnimScale) {
      this(soft, nightMode, fontScale, location, sensors, data, sdcard, bluetooth, peripherals, health, replay, clock, timezone, animScale, broadcasts, maxFps, identity, settings, explicitFontScale, explicitAnimScale, java.util.List.of(), null, null, dev.apksim.net.HarFile.MatchConfig.DEFAULT, false, 32, ArtFold.State.OPEN, null, null, java.util.List.of(), null, false, null, null, java.util.List.of(), false, true);
    }

    Environment(boolean soft, int nightMode, float fontScale, String location, java.util.List<String> sensors,
                java.util.List<String> data, java.util.List<String> sdcard, boolean bluetooth,
                java.util.List<String> peripherals, java.util.List<String> health, HarReplay replay, String clock, String timezone,
                float animScale, java.util.List<String> broadcasts, int maxFps, DeviceIdentity identity,
                java.util.List<String> settings, boolean explicitFontScale, boolean explicitAnimScale,
                java.util.List<String> networkHosts, String networkTrust) {
      this(soft, nightMode, fontScale, location, sensors, data, sdcard, bluetooth, peripherals, health, replay, clock, timezone, animScale, broadcasts, maxFps, identity, settings, explicitFontScale, explicitAnimScale, networkHosts, networkTrust, null, dev.apksim.net.HarFile.MatchConfig.DEFAULT, false, 32, ArtFold.State.OPEN, null, null, java.util.List.of(), null, false, null, null, java.util.List.of(), false, true);
    }

    void initialize(Vm vm, Connectivity.Profile profile) {
      vm.framework.realtimeClock = realtimeClock;
      vm.framework.graphics.gles = gles;
      if (rec != null && rec.active() && vm.recorder == null) vm.recorder = new ArtRecorder(vm, null, rec);
      if (clock != null) vm.clockOffset = java.time.Instant.parse(clock).toEpochMilli() - System.currentTimeMillis();
      if (timezone != null) java.util.TimeZone.setDefault(java.util.TimeZone.getTimeZone(timezone));
      vm.framework.setMaxFps(maxFps);
      ArtFold.of(vm).initial(foldState);
      if (!sysfs.isEmpty()) ArtSysfs.of(vm).seed(sysfs);
      ArtSystemBars.of(vm).configure(statusBar, navBar, vm.instrumentation != null);
      identity.initialize(vm);
      vm.natives.skipLibraries(skipLibraries);
      profile.initialize(vm);
      vm.net.setMatchConfig(matchConfig);
      vm.net.inspector.configure(networkInspect, networkInspectRules);
      for (String host : networkHosts) vm.net.map(host);
      if (networkTrust != null) {
        try { vm.net.trust(networkTrust); }
        catch (Exception e) { throw new IllegalArgumentException("--network-trust: " + e.getMessage(), e); }
      }
      if (recordFile != null) vm.net.startRecord(recordFile, matchConfig);
      HarReplay.install(vm, replay);
      Bluetooth.initial(vm, bluetooth);
      for (String device : peripherals) {
        String result = Bluetooth.ble(vm, "add " + device);
        if (result.startsWith("error:")) throw new IllegalArgumentException("--ble " + result);
      }
    }

    void apply(Vm vm) throws IOException { apply(vm, false); }

    void apply(Vm vm, boolean restarting) throws IOException {
      for (String spec : health) HealthConnect.of(vm).add(vm, spec);
      if (location != null && (!location.contains(",") || !Commands.device(vm, "location", location).equals("ok")))
        throw new IllegalArgumentException("--location takes LAT,LNG");
      for (String sensor : sensors) {
        String reply = Commands.device(vm, "sensor", sensor);
        if (reply.startsWith("error:")) throw new IllegalArgumentException("--sensor " + reply);
      }
      vm.framework.animScale = animScale;
      vm.framework.soft = soft;
      vm.framework.context.nightMode = nightMode;
      vm.framework.fontScale = fontScale;
      // Ordinary settings have already been restored, including shell writes and deletions.
      DeviceSettings.applySettings(vm, restarting ? DeviceSettings.liveSeeds(settings) : settings, explicitFontScale, explicitAnimScale);
      if (!data.isEmpty() || !sdcard.isEmpty()) DataSlot.seed(vm, data, sdcard);
    }
  }

  public static void main(String[] args) {
    Main main = new Main();
    Vm[] running = main.running;
    try {
      // Registered first, so removed after everything in it.
      if (Boolean.getBoolean("apksim.sandbox")) new File(System.getProperty("java.io.tmpdir")).deleteOnExit();
      // Even invalid options must release the directory. Children inherit the launcher's PID.
      String binderDir = System.getProperty("apksim.art.binderDir");
      if (binderDir != null && Long.getLong("apksim.art.binderOwner", -1L) == ProcessHandle.current().pid())
        new File(binderDir).deleteOnExit();
      if (args.length > 0 && args[0].equals("--standby")) args = Standby.await(args.length > 1);
      main.parse(args);
      if (main.headless || main.testApk != null) System.setProperty("java.awt.headless", "true");
      main.run();
      Standby.returned();
      // A native library's thread destructor that calls Java hangs a thread that ends after the VM has: this very one.
      if (main.nativeMode != GuestNatives.Mode.OFF) Standby.exit(0);
    } catch (Throwable t) { die(running[0], t); }
  }

  /** What a standby does while it waits for a launch: one of its own, whose first frame nobody sees. */
  static void warmUp(Path apk) throws Exception {
    Main main = new Main();
    main.waiting = true;
    main.parse(new String[] {"--headless", "--no-network", "--exit-after-first-frame", apk.toString()});
    main.run();
  }

  private static void saveCrashBundle(Vm vm, Throwable t) {
    if (vm == null || vm.recorder == null) return;
    if (vm.uncaught(t) instanceof Vm.Thrown e) {
      StringWriter sw = new StringWriter();
      sw.write(String.valueOf(e.getMessage()));
      sw.write('\n');
      try { vm.stack.print(vm, e.value, new PrintWriter(sw)); } catch (Throwable ignored) {}
      vm.recorder.saveCrash(vm.framework, sw.toString());
    }
  }

  /** Says why the app or the engine ended, and exits. */
  static void die(Vm vm, Throwable t) {
    if (vm != null) t = vm.uncaught(t);
    try { ArtTracer.stopOnExit(); } catch (Throwable ignored) {}
    saveCrashBundle(vm, t);
    if (vm != null && vm.recorder != null) vm.recorder.awaitSaves();
    if (vm != null && vm.processes != null) {
      try { vm.processes.close(); } catch (Throwable ignored) {}
    }
    if (t instanceof Vm.Thrown e) {
      System.err.println("[apksim] art: app exception: " + e.getMessage());
      StringWriter trace = new StringWriter();
      if (vm != null) try { vm.stack.print(vm, e.value, new PrintWriter(trace)); } catch (RuntimeException | Error ignored) {}
      CrashRecord.write(10, vm, trace.toString().isEmpty() ? e.getMessage() : trace.toString(), CrashRecord.enginesOwn(trace.toString()));
      // As Android's own log has it: scripts, crash reporters and `apksim serve` look for these lines.
      if (vm != null) System.err.println("E/AndroidRuntime: FATAL EXCEPTION: " + (vm.threads.isMain() ? "main" : Thread.currentThread().getName())
          + "\nProcess: " + vm.framework.context.pkg + ", PID: " + ProcessHandle.current().pid());
      if (vm != null) try { vm.stack.print(vm, e.value, new PrintWriter(System.err)); }
      catch (RuntimeException | Error ignored) { System.err.println("  its stack trace failed: " + ignored); }
      // One that the engine's own Java threw: where, since the app has no part in it.
      if (e.getCause() != null)
        for (int i = 0; i < Math.min(4, e.getCause().getStackTrace().length); i++) System.err.println("  host " + e.getCause().getStackTrace()[i]);
      Standby.exit(10);
    }
    if (vm != null) vm.stack.where(t, null);
    if (t instanceof IOException || t instanceof IllegalArgumentException || t instanceof UnsupportedOperationException || t instanceof IndexOutOfBoundsException) {
      System.err.println("[apksim] art: " + t.getMessage());
      for (Throwable frame : t.getSuppressed()) System.err.println("  " + frame.getMessage());
      // A bad APK or option is the other two's.
      if (vm != null && !(t instanceof IOException || t instanceof IllegalArgumentException)) CrashRecord.write(2, vm, t, true);
      Standby.exit(2);
    }
    t.printStackTrace();
    if (vm != null) CrashRecord.write(1, vm, t, true);
    Standby.exit(1);
  }

  // instrument.py may kill this process as soon as it sees APKSIM_EXIT. Wait for run() to return
  // (coverage is written after INSTRUMENTATION_CODE) and retire the watchdog before reporting a status.
  private void exitMarks(int code, Thread watchdog) {
    long start = System.nanoTime();
    if (watchdog != null) {
      watchdog.interrupt();
      boolean interrupted = false;
      while (watchdog.isAlive()) {
        try { watchdog.join(); }
        catch (InterruptedException e) { interrupted = true; }
      }
      if (interrupted) Thread.currentThread().interrupt();
    }
    long stopped = System.nanoTime();
    System.out.flush();
    System.err.flush();
    long flushed = System.nanoTime();
    StringBuilder live = new StringBuilder();
    for (Thread thread : Thread.getAllStackTraces().keySet()) {
      if (thread != Thread.currentThread() && thread.isAlive() && !thread.isDaemon()) live.append(' ').append(thread.getName());
    }
    System.err.printf(java.util.Locale.ROOT, "[apksim] exit marks: ART watchdog %.3f ms, output flush %.3f ms; non-daemon threads:%s%n",
        (stopped - start) / 1_000_000.0, (flushed - stopped) / 1_000_000.0, live.length() == 0 ? " none" : live);
    System.err.flush();
    System.out.println("APKSIM_EXIT: " + exitTag + code);
    System.out.flush();
  }

  private void run() throws Exception {
    Gpu.choose(renderer);
    long start = ProcessHandle.current().info().startInstant().orElseGet(java.time.Instant::now).toEpochMilli();
    String asked = System.getProperty("apksim.art.t0", System.getenv("APKSIM_T0"));
    if (asked != null) start = Long.parseLong(asked);
    Thread watchdog = null;
    if (timeout > 0) {
      watchdog = new Thread(() -> {
        try { TimeUnit.SECONDS.sleep(timeout); }
        catch (InterruptedException e) { return; }
        System.err.println("[apksim] exit 124: --timeout " + timeout + " reached");
        System.err.println("[apksim] art: --timeout " + timeout);
        try { ArtTracer.stopOnExit(); } catch (Throwable ignored) {}
        Vm current = running[0];
        if (current != null) {
          if (current.bundles != null) current.bundles.watchdog(current, "timed out after " + timeout + " s");
          current.threads.dump(System.err);
          if (current.processes != null) try { current.processes.close(); } catch (Throwable ignored) {}
        }
        Standby.exit(124);
      }, "apksim-art-timeout");
      watchdog.setDaemon(true);
      watchdog.start();
    }
    System.err.println("[apksim] experimental art engine: local DEX interpreter, trusted APKs only");
    if (testApk != null && Boolean.getBoolean(AdbTests.SETTINGS_PROPERTY))
      settings.addAll(AdbTests.readSettings(System.in));
    if (headerFile != null) ArtDownloader.readHeaderFile(headerFile, downloadHeaders);
    if (ArtDownloader.isUrl(apkSpec)) {
      apk = ArtDownloader.download(apkSpec, downloadHeaders, downloadNetrc, networkTrust);
    }
    InstalledApks inputs = new InstalledApks(apk);
    nativeMode = chooseNative(inputs);
    dev.apksim.net.HarFile.MatchConfig matchConfig = buildMatchConfig();
    Environment environment = new Environment(soft, nightMode, fontScale, location, sensors, dataFiles, sdcardFiles,
        bluetooth, peripherals, health, loadReplay(matchConfig), clockSpec, timezone, animScale, broadcasts, maxFps, identity,
        java.util.List.copyOf(settings), explicitFontScale, explicitAnimScale, java.util.List.copyOf(networkHosts), networkTrust,
        recordFile, matchConfig, networkInspect, networkInspectRules,
        foldState, statusBar, navBar, java.util.List.copyOf(sysfs), skin, explicitDevice, deviceKind,
        recConfig.active() ? recConfig : null, java.util.List.copyOf(skipLibraries), realtimeClock, gles);
    boolean allowWebNet = onlineWebView && !noNetwork && (recording == null || unmatchedPolicy() == HarReplay.UnmatchedPolicy.FETCH);
    if (testApk == null && !waiting) Pacing.raise();
    Apk archive = Apk.read(inputs);
    if (testApk != null) {
      if (nativeWebView) dev.apksim.webview.Mac.require(onlineWebView, allowWebNet);
      TestBundles.Config bundleConfig = bundlesDir == null ? null
          : new TestBundles.Config(bundlesDir, bundlesAll, bundlesMax, java.util.List.copyOf(bundlesRedact), reproArgs);
      var options = new InstrumentationRun.Options(bundleConfig, coverageDir, testOutputs, testWorker, pooled, running, nativeWebView, moveSharedData,
          declaredProcesses ? testChildFlags() : null, movieDir == null ? null
              : new TestMovies.Config(movieDir, movieMode.equals("all"), movieWidth, movieHeight, movieFps));
      int code = InstrumentationRun.run(archive, apk, testApk, arguments, locale, device, permissions, profile, nativeMode,
          plugins, environment, options);
      ArtRecorder.resetStaticFlags();
      if (Boolean.getBoolean("apksim.exitMarks")) exitMarks(code, watchdog);
      Standby.exit(code);
      return;
    }
    // Keep the watchdog and the control socket across guest restarts. A new guest gets
    // its own classes, threads and Application. No host arguments come from the guest.
    try (Control control = new Control(port, token); AppRestarts restarts = new AppRestarts()) {
      ArtWatchdog anr = new ArtWatchdog(debug ? 0 : anrTimeout);
      try {
        for (;;) {
          try {
            launch(archive, start, environment, control, restarts, anr);
            return;
          } catch (AppRestarts.Restart restart) {
            if (restart.getSuppressed().length != 0) throw restart; // closing or saving failed
            control.restarted();
            start = System.currentTimeMillis();
            activity = null;
            noActivity = false;
            restoreCheckpoint = null;
            launchFlags.clear();
            dataFiles.clear();
            sdcardFiles.clear();
            broadcasts.clear();
            System.err.println("[apksim] restart: launching the app again in a fresh ART guest");
          }
        }
      } finally {
        anr.stop();
      }
    }
  }

  private void launch(Apk archive, long start, Environment environment, Control control, AppRestarts restarts, ArtWatchdog anr) throws Exception {
    var manifest = archive.manifest();
    ArtCheckpoint.Snapshot restoredCp = restoreCheckpoint != null && !restarts.restarted()
        ? ArtCheckpoint.read(restoreCheckpoint, apk, manifest.packageName()) : null;
    String target = noActivity || restoredCp != null ? null : archive.launchTarget(activity);
    Vm vm = new Vm(archive.files(), manifest.packageName());
    vm.framework.manifest = manifest;
    if (!peers.isEmpty()) vm.framework.peers = new PeerApps(vm, peers);
    vm.framework.snapshot = snapshot;
    if (!uiInspect.isEmpty()) {
      vm.state(Inspection.class, unused -> new Inspection()).configureStartup(vm.framework, uiInspect);
    }
    ArtRecorder.resetStaticFlags();
    vm.recorder = new ArtRecorder(vm, apk, recConfig);
    if (traceFile != null) {
      long sampleMs = Math.max(1L, Long.getLong("apksim.trace.samplesMs", 5L));
      String started = ArtTracer.start(vm, traceFile, traceSamples, sampleMs);
      if (started.startsWith("error:")) throw new IOException(started);
      System.err.println("[apksim] " + started);
    }
    running[0] = vm;
    vm.watchdog = anr;
    anr.attach(vm);
    anr.turn(true);
    if (child) {
      vm.processes = ArtProcesses.createChild(vm, apk);
      ArtProcesses.Told t = vm.processes.told();
      locale = t.locale();
      nightMode = t.nightMode();
      fontScale = t.fontScale();
      animScale = t.animScale();
      if (!noNetwork && t.networkProfile() != null && !t.networkProfile().isEmpty()) {
        try { profile = Connectivity.Profile.parse(t.networkProfile()); }
        catch (IllegalArgumentException ignored) {}
      }
      dev.apksim.net.HarFile.MatchConfig childConfig = buildMatchConfig();
      environment = new Environment(soft, nightMode, fontScale, location, sensors, java.util.List.of(), java.util.List.of(),
          bluetooth, peripherals, health, loadReplay(childConfig), clockSpec, timezone, animScale, broadcasts, maxFps, identity,
          java.util.List.of(), true, true, java.util.List.copyOf(networkHosts), networkTrust,
          recordFile, childConfig, networkInspect, networkInspectRules,
          foldState, statusBar, navBar, java.util.List.copyOf(sysfs), skin, explicitDevice, deviceKind, null,
          java.util.List.copyOf(skipLibraries), realtimeClock, gles);
    } else {
      if (declaredProcesses && manifest.hasSecondaryProcesses()) vm.processes = ArtProcesses.createHub(vm, apk, childBaseFlags());
    }
    if (nativeWebView) {
      dev.apksim.webview.Mac.require(onlineWebView, onlineWebView && !noNetwork && (recording == null || unmatchedPolicy() == HarReplay.UnmatchedPolicy.FETCH));
      vm.nativeWebView = true;
    }
    // A thread's failure ends the app also while its main thread waits for something, perhaps for that thread.
    vm.threads.fatal = t -> die(vm, t);
    vm.resources.install(archive.installed(), restoredCp != null && !restoredCp.device().locale().isEmpty() ? restoredCp.device().locale() : locale);
    vm.framework.gaps.on = !gapsFail;
    environment.initialize(vm, profile);
    if (control != null) {
      vm.framework.onCancelInput = control.stream::cancelInput;
      if (port >= 0 && !mic.equals("off")) control.microphone = Microphone.of(vm);
      if (port >= 0 && Camera.enabled(vm)) control.cameras = vm;
      if (port >= 0) control.radio = vm;
      if (control.inspector != null) vm.net.inspector.adopt(control.inspector);
      control.inspector = vm.net.inspector;
    }
    if (adbPort >= 0) AdbListeners.enable(vm);
    // One process runs one app. Its library formats and compares with the app's locale.
    java.util.Locale.setDefault(vm.resources.locale());
    // Threads the library starts for the app (Timer, executors) report like the app's own.
    Thread.setDefaultUncaughtExceptionHandler(threads(vm));
    Framework app = vm.framework;
    app.noActivity = noActivity;
    // The child received the current grant set through the launch pipe, including later revocations.
    if (!child || permissions.equals("deny")) app.prompts.policy(permissions);
    app.prompts.hasControl = child || port >= 0 || adbPort >= 0;
    app.prompts.showDialogs = !headless || !app.prompts.hasControl || permissions.equals("screen");
    manifest.resources = id -> {
      var value = vm.resources.resolve(id, 0);
      return value == null ? 0 : value.data();
    };
    DisplayControls.device(app, device, environment.deviceKind());
    if (launcher && !child) app.launcher.enable();
    ArtSkin.of(vm).launch(app, environment.skin(), environment.explicitDevice(), environment.deviceKind());
    java.util.List<Path> hostPlugins = new java.util.ArrayList<>(plugins);
    GuestPlugins guestPlugins = plugins.isEmpty() ? null : GuestPlugins.take(hostPlugins);
    try (Database databases = app.database;
         AutoCloseable data = restarts.enter(vm, child ? null : slots, fresh,
             !noRelaunch && !once && !allowNative && !translateArm && !nativeWebView && plugins.isEmpty()
                 && vm.processes == null && adbPort < 0 && recording == null);
         GuestThreads threads = vm.threads;
         ServicePlugins installed = hostPlugins.isEmpty() ? null : ServicePlugins.open(vm, hostPlugins);
         AutoCloseable guests = guestPlugins == null ? null : () -> app.guestPlugins.close();
         ArtProcesses others = vm.processes) { // they end before the data slot is saved
      if (guestPlugins != null) guestPlugins.attach(vm);
      // Share the control wait with guest loopers. A full queue already guarantees a wakeup.
      Control.Request wake = new Control.Request(null);
      vm.wakeup = () -> { if (!control.requests.contains(wake)) control.requests.offer(wake); };
      if (nativeMode != GuestNatives.Mode.OFF) {
        vm.natives.moveSharedData = moveSharedData;
        vm.natives.enable(archive.installed().libraries(), nativeMode);
        if (!vm.natives.translates())
          System.err.println("[apksim] APK native code has " +
              (Boolean.getBoolean("apksim.sandbox") ? "this account's access to the host, inside the sandbox" : "unrestricted access to this host"));
      }
      environment.apply(vm, restarts.restarted());
      if (restoredCp != null) {
        ArtCheckpoint.restoreEnvironment(vm, app, restoredCp);
        if (soft) app.soft = true;
        ArtCheckpoint.restoreData(vm, restoredCp);
      }
      if (adbPort >= 0) AdbTests.configure(vm, apk, locale, device, permissions, environment.settings());
      if (installed != null) {
        installed.faces.addAll(faces);
        installed.faces.add(apk.toAbsolutePath().normalize());
      }
      app.application(manifest.application());
      AppRestarts.check(vm);
      boolean startAtLauncher = app.launcher.enabled() && (noActivity || (!app.profile.watch() && activity == null));
      if (restoredCp != null) {
        ArtCheckpoint.restoreStack(vm, app, restoredCp);
        System.err.println("[apksim] restore: checkpoint #" + restoredCp.id() + " (" + restoredCp.activities().size() + " activities)");
      } else if (startAtLauncher) {
        if (target != null) {
          app.launchDescriptor = target;
          app.launchFlags = launchFlags;
        }
        app.launcher.startAtHome();
      } else if (!noActivity) {
        app.launch(target, launchFlags);
      }
      if (app.launcher.enabled() && watchfaceApk != null) {
        String wfRes = ArtWearWatchFaces.of(vm).command("show " + watchfaceApk);
        if (wfRes.startsWith("error:")) throw new IllegalArgumentException(wfRes);
      }
      AppRestarts.check(vm);
      for (String b : broadcasts) {
        Broadcasts.sendShell(vm, b);
        AppRestarts.check(vm);
      }
      threads.checkFailure();
      if (app.finished()) return;
      if (!listening) {
        control.listen(apk, device);
        listening = true;
      }
      Display.Options winOpts = new Display.Options(windowMode, windowX, floatOnTop);
      try (AdbServer adb = AdbServer.listen(adbPort, vm, control);
           Display window = headless || java.awt.GraphicsEnvironment.isHeadless() ? null :
          new Display(manifest.packageName(), control.requests, winOpts)) {
        activeWindow = window;
        Pickers.of(vm).window = window == null ? null : window.frame();
        if (!noActivity || app.launcher.isShown()) {
          // The app can hold its first frame back until it has something to show.
          long hold = System.currentTimeMillis() + 15_000;
          while (app.held && !app.finished() && System.currentTimeMillis() < hold) {
            threads.checkFailure();
            app.turn();
            Thread.sleep(Math.min(app.nextDelay(), 4));
          }
          if (app.finished()) return;
          if (app.held) System.err.println("[apksim] art: a pre-draw listener still holds the first frame after 15 s");
          if (window == null && shot == null) Scratch.done(app.render()); // time an actual rasterized first frame
          if (window != null) {
            Gpu.live = true;
            window.show(app, app.render());
            System.err.println("[apksim] window-open " + (System.currentTimeMillis() - start) + " ms");
          }
          if (shot != null) {
            if (snapshot) {
              anr.hold();
              try {
                String settled = Settle.waitFor(app, 10_000, 200, 1000);
                if (settled.startsWith("error:")) System.err.println("[apksim] snapshot: " + settled);
              } finally {
                anr.release();
              }
            }
            anr.hold();
            try {
              String answer = app.command("shot " + shot.toAbsolutePath());
              if (answer.startsWith("error:")) throw new IOException(answer);
            } finally {
              anr.release();
            }
          }
          // Surface callbacks can fail on a guest worker while the UI thread draws.
          // An exit-after-first-frame launch never enters the normal failure check below.
          AppRestarts.check(vm);
          threads.checkFailure();
          System.err.println("[apksim] first-frame " + (System.currentTimeMillis() - start) + " ms");
          if (once) return;
        }
        int shown = app.frames();
        IdleTrim trim = new IdleTrim(new IdleTrim.Heap() {
          @Override public long used() { return Runtime.getRuntime().totalMemory() - Runtime.getRuntime().freeMemory(); }
          @Override public void collect(boolean rest) { vm.trim(); if (rest) HeapPages.collect(); else System.gc(); }
        }, System::nanoTime);
        Control.Request held = null;
        var settling = new java.util.ArrayList<Settle>();
        while (!quit && !app.finished()) {
          anr.turn(false);
          threads.checkFailure();
          app.turn();
          if (app.finished()) break;
          control.stream.turn(app, shown != app.frames());
          if (shown != app.frames()) {
            if (window != null) window.show(app, app.render());
            trim.drawn();
            shown = app.frames();
          }
          if (vm.recorder != null) vm.recorder.maybeCheckpoint(app, false);
          long waitNs = SignIn.tick(vm, ScreenStream.limit(app.nextDelayNanos()));
          long waitMs = (waitNs + 999_999L) / 1_000_000L;
          long trimMs = trim.poll(waitMs);
          if (trimMs < waitMs) waitNs = trimMs * 1_000_000L;
          if (!settling.isEmpty()) {
            settling.removeIf(pending -> pending.done(app));
            if (!settling.isEmpty()) waitNs = Math.min(waitNs, 8_000_000L);
          }
          AppRestarts.check(vm);
          Control.Request r = held;
          anr.idle();
          if (held == null) r = control.poll(waitNs);
          else Thread.sleep(Math.min(Math.max(1L, waitNs / 1_000_000L), 5L)); // the commands behind it wait too
          if (r == null) continue;
          anr.turn(false); // cancelling a gesture during a handoff can call the app
          if (held == null && control.handled(r, app)) continue;
          String line = r.line();
          if (r.window() && app.behind.away && !app.launcher.isShown()) line = "resume"; // a click on the home screen's place
          else line = control.stream.input(app, line);
          boolean checked = line.startsWith("checked ");
          if (checked) line = line.substring(8);
          if (held == null && !r.window()) log(line);
          held = LateTrees.of(vm).holds(vm, line) ? r : null;
          if (held != null) continue;
          String result;
          if (line.equals("settle") || line.startsWith("settle ")) {
            try {
              settling.add(new Settle(r, checked, line, app.frames()));
              continue;
            } catch (IllegalArgumentException bad) {
              result = "error: usage: settle [MAX_MS] [QUIET_MS] [HORIZON_MS] [tree [MS]]";
            }
          } else {
            int sp = line.indexOf(' ');
            String verb = sp < 0 ? line : line.substring(0, sp);
            boolean hostCmd = ArtWatchdog.hostOwned(verb);
            if (hostCmd) anr.hold();
            try { result = answer(vm, line); }
            catch (IOException | InvalidPathException e) { result = "error: " + e.getMessage(); }
            finally { if (hostCmd) anr.release(); }
          }
          AppRestarts.check(vm);
          r.answer().complete((checked ? (result.startsWith("error:") ? "failed " : "ok ") : "") + result);
          if (quit || app.finished()) r.sent().await(1, TimeUnit.SECONDS);
        }
      } catch (Vm.Thrown e) {
        anr.idle();
        saveCrashBundle(vm, e);
        throw e;
      }
    } finally {
      anr.idle();
      vm.net.flush();
      activeWindow = null;
      try { ArtTracer.stopOnExit(); } catch (Throwable ignored) {}
      if (vm.recorder != null) {
        try { vm.recorder.awaitSaves(); } catch (Throwable ignored) {}
        ArtRecorder.resetStaticFlags();
      }
      if (nativeWebView) dev.apksim.webview.Mac.reset();
      if (Boolean.getBoolean("apksim.art.exitStats"))
        System.err.println("[apksim] exit-stats " + answer(vm, "stats"));
    }
  }

  private static Thread.UncaughtExceptionHandler threads(Vm vm) {
    return (thread, failure) -> {
      if (thread.getName().startsWith("apksim-")) failure.printStackTrace();
      else vm.threads.uncaught(thread, failure);
    };
  }

  /** So that a scripted session can be followed afterwards. Not each move of a drag, nor what is typed. */
  private static void log(String line) {
    if (line.startsWith("touch move") || line.equals("redraw")) return;
    System.err.printf("[apksim] control %tT %s%n", System.currentTimeMillis(), dev.apksim.CommandLog.shown(line.strip().split("\\s+")));
  }

  private String answer(Vm vm, String line) throws IOException {
    if (line.equals("package")) return vm.framework.context.pkg;
    if (line.equals("ping")) return "pong";
    if (line.equals("quit") || line.startsWith("quit ")) {
      quit = true;
      return "ok";
    }
    if (line.equals("window") || line.startsWith("window ")) {
      String arg = line.length() > 6 ? line.substring(7).trim() : "";
      if (activeWindow == null) return arg.isEmpty() ? "none" : "error: no window";
      return activeWindow.command(arg);
    }
    if (line.equals("stats")) return Stats.read(vm.framework.frames(), vm.loaded(), vm.instructions()) + " lastDown=" + vm.framework.windows.lastAt + vm.jit.stats() + vm.natives.stats();
    if (line.equals("uiautomator dump --compressed")) return AdbShell.dump(vm.framework, true);
    if (line.equals("uiautomator dump")) return AdbShell.dump(vm.framework);
    if (line.startsWith("settings ")) return DeviceSettings.shell(vm, AdbShell.words(line)).stripTrailing();
    if (line.equals("gfxinfo") || line.equals("gfxinfo reset")) return AdbTools.graphics(vm.framework, line.endsWith("reset"));
    if (line.equals("screencap -p")) return AdbShell.capture(vm.framework);
    if (line.startsWith("am start -n ")) return AdbShell.start(vm.framework, line.substring(12));
    if (line.startsWith("am start -d ")) return AdbShell.view(vm.framework, line.substring(12));
    return vm.framework.command(line);
  }

  /**
   * As on a phone, and on the default engine, an app's libraries load without an option: on a Mac's processor inside the
   * sandbox, else in the interpreter, which gives them no access to the host.
   */
  GuestNatives.Mode chooseNative() throws IOException { return chooseNative(new InstalledApks(apk)); }

  private GuestNatives.Mode chooseNative(InstalledApks installed) throws IOException {
    // Leave the parsed options alone. Children get the same options and restarts reuse the same mode.
    if (translateArm) return GuestNatives.Mode.INTERPRET;
    if (allowNative) return GuestNatives.Mode.ALLOW_HOST;
    if (noNative || !installed.hasArm64())
      return GuestNatives.Mode.OFF;
    return recording == null && HostArm.possible() && Boolean.getBoolean("apksim.sandbox")
        ? GuestNatives.Mode.ARM64 : GuestNatives.Mode.INTERPRET;
  }

  /** A call without an implementation fails in the processes of an app under test too, not only in the test's own. */
  private java.util.List<String> testChildFlags() {
    java.util.List<String> flags = childBaseFlags();
    flags.add("--gaps-fail");
    return flags;
  }

  java.util.List<String> childBaseFlags() {
    java.util.List<String> flags = new java.util.ArrayList<>();
    if (noNetwork) {
      flags.add("--no-network");
      flags.add("--network-profile");
      flags.add(profile.shape().spec());
    }
    if (nativeWebView) { flags.add("--webview"); flags.add(onlineWebView ? "on" : "offline"); }
    for (String host : networkHosts) { flags.add("--network-host"); flags.add(host); }
    if (networkTrust != null) { flags.add("--network-trust"); flags.add(networkTrust); }
    flags.add("--permissions");
    flags.add(!headless && permissions.equals("ask") ? "screen" : permissions);
    flags.add("--max-fps");
    flags.add(Integer.toString(maxFps));
    if (allowNative) flags.add("--allow-native");
    if (noNative) flags.add("--no-native");
    if (translateArm) flags.add("--translate-arm64");
    if (moveSharedData) flags.add("--move-shared-data");
    if (!gles) { flags.add("--gles"); flags.add("off"); }
    if (renderer != Gpu.Renderer.AUTO) { flags.add("--renderer"); flags.add(renderer.name().toLowerCase(java.util.Locale.ROOT)); }
    for (String lib : skipLibraries) { flags.add("--skip-library"); flags.add(lib); }
    if (!bluetooth) { flags.add("--bluetooth"); flags.add("off"); }
    identity.appendTo(flags);
    if (biometrics != null) { flags.add("--biometrics"); flags.add(biometrics); }
    for (String spec : health) { flags.add("--health"); flags.add(spec); }
    for (String p : peripheralArgs) { flags.add("--ble"); flags.add(p); }
    for (String s : sysfs) { flags.add("--sysfs"); flags.add(s); }
    if (foldState != ArtFold.State.OPEN) { flags.add("--fold"); flags.add(foldState.name().toLowerCase(java.util.Locale.ROOT)); }
    if (statusBar != null) { flags.add("--status-bar"); flags.add(statusBar ? "on" : "off"); }
    if (navBar != null) { flags.add("--nav-bar"); flags.add(navBar); }
    if (skin != null) { flags.add("--skin"); flags.add(skin); }
    if (deviceKind != null) { flags.add("--device-kind"); flags.add(deviceKind); }
    if (recording != null) { flags.add("--network"); flags.add("replay"); flags.add(recording.toAbsolutePath().toString()); }
    // Do not pass --network record FILE to child processes: each child would overwrite the parent's HAR.
    flags.add("--anr-timeout");
    flags.add(Integer.toString(debug ? 0 : anrTimeout));
    if (networkInspect) { flags.add("--network-inspect"); flags.add("--network-inspect-rules"); flags.add(Integer.toString(networkInspectRules)); }
    if (networkRedact != null) { flags.add("--network-redact"); flags.add(networkRedact); }
    if (networkMatch != null) { flags.add("--network-match"); flags.add(networkMatch); }
    if (networkLoose) flags.add("--network-loose");
    if (networkUnmatched != null) { flags.add("--network-unmatched"); flags.add(networkUnmatched); }
    if (networkIgnoreHeader != null) { flags.add("--network-ignore-header"); flags.add(networkIgnoreHeader); }
    if (networkIgnoreQuery != null) { flags.add("--network-ignore-query"); flags.add(networkIgnoreQuery); }
    if (!networkReplayMark) { flags.add("--network-replay-mark"); flags.add("off"); }
    if (networkReplayTiming) { flags.add("--network-replay-timing"); flags.add("recorded"); }
    if (wifiOpt != null) { flags.add("--wifi"); flags.add(wifiOpt ? "on" : "off"); }
    if (cellularOpt != null) { flags.add("--cellular"); flags.add(cellularOpt ? "on" : "off"); }
    if (wifiSignalOpt != null) { flags.add("--wifi-signal"); flags.add(Integer.toString(wifiSignalOpt)); }
    return flags;
  }
}
