package dev.apksim.art;

import dev.apksim.CameraFeed;
import dev.apksim.art.Vm.Obj;
import java.awt.Color;
import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.PrintWriter;
import java.io.Reader;
import java.net.Socket;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import javax.imageio.ImageIO;

/**
 * Simulated Camera2 and legacy Camera devices (`--camera fake|fake=IMAGE`). Declares back ("0", sensor 90°) and front ("1", sensor 270°)
 * cameras with 30 fps delivery into ImageReaders, SurfaceTextures, preview views, and encoder/recorder Surfaces.
 */
final class Camera implements AutoCloseable {
  static final String P = "Landroid/hardware/camera2/";
  static final long PERIOD = 1_000_000_000L / 30;
  static final Set<String> FEATURES = Set.of(
      "android.hardware.camera", "android.hardware.camera.any", "android.hardware.camera.front");
  static final Component APP = new Component("com.android.camera2", "com.android.camera.CameraActivity");

  private static final String MANAGER = P + "CameraManager;";
  private static final String DEVICE = P + "CameraDevice;";
  private static final String SESSION = P + "CameraCaptureSession;";
  private static final String ACCESS_EXCEPTION = P + "CameraAccessException;";
  private static final String CAPTURE_FAILURE = P + "CaptureFailure;";
  private static final String EXTENSION = P + "CameraExtensionCharacteristics;";
  private static final int[] DEFAULT_SIZES = {1920, 1080, 1440, 1080, 1280, 720, 1024, 768, 960, 720, 640, 480, 320, 240};
  private static final CameraFrames OFF = new CameraFrames("off", null, Color.BLACK);

  record Options(String mode, String sizes) {
    Options {
      if (mode == null) mode = "off";
      if (!mode.equals("off") && !mode.equals("fake") && !mode.startsWith("fake="))
        throw new IllegalArgumentException("--camera takes off|fake|fake=IMAGE");
      if (sizes != null) parseSizes(sizes);
    }

    boolean enabled() { return mode.equals("fake") || mode.startsWith("fake="); }

    void appendTo(List<String> args) {
      if (!mode.equals("off")) { args.add("--camera"); args.add(mode); }
      if (sizes != null) { args.add("--camera-sizes"); args.add(sizes); }
    }
  }

  private static int[] parseSizes(String spec) {
    if (spec == null || spec.isEmpty()) return DEFAULT_SIZES.clone();
    LinkedHashSet<Long> seen = new LinkedHashSet<>();
    for (String part : spec.split(",", -1)) {
      String[] wh = part.trim().toLowerCase(Locale.ROOT).split("x", -1);
      if (wh.length != 2) throw new IllegalArgumentException("--camera-sizes takes WxH[,WxH...] (16-8192 each)");
      int w, h;
      try {
        w = Integer.parseInt(wh[0]);
        h = Integer.parseInt(wh[1]);
      } catch (NumberFormatException e) {
        throw new IllegalArgumentException("--camera-sizes takes WxH[,WxH...] (16-8192 each)", e);
      }
      if (w < 16 || h < 16 || w > 8192 || h > 8192)
        throw new IllegalArgumentException("--camera-sizes takes WxH[,WxH...] (16-8192 each)");
      seen.add((long) Math.max(w, h) << 32 | Math.min(w, h));
    }
    int[][] pairs = new int[seen.size()][];
    int i = 0;
    for (long s : seen) pairs[i++] = new int[]{(int) (s >>> 32), (int) s};
    Arrays.sort(pairs, (a, b) -> Long.compare((long) b[0] * b[1], (long) a[0] * a[1]));
    int[] flat = new int[pairs.length * 2];
    for (int j = 0; j < pairs.length; j++) {
      flat[j * 2] = pairs[j][0];
      flat[j * 2 + 1] = pairs[j][1];
    }
    return flat;
  }

  final Vm vm;
  final int[] sizes;
  final int width, height;
  private final String initialMode;
  private volatile CameraFrames frames = CameraFrames.PATTERN;
  /** What a program sends over `camerawatch`: seen instead of [frames], unless those are OFF. */
  private final CameraFeed<CameraFrames> feed = new CameraFeed<>(this::state, Camera::sent, sent -> {});
  private final CopyOnWriteArrayList<Socket> programs = new CopyOnWriteArrayList<>();
  private volatile boolean closed;
  private final Map<String, Obj> characteristics = new ConcurrentHashMap<>();

  // Availability callbacks and open camera devices (guarded by availability).
  private final Map<Object, Dispatcher> availability = new LinkedHashMap<>();
  private final Map<String, Device> open = new LinkedHashMap<>();
  private final Set<Device> activeDevices = Collections.newSetFromMap(new ConcurrentHashMap<>());
  private final AtomicInteger sequences = new AtomicInteger();

  // Camera thread state (guarded by this).
  private volatile ScheduledThreadPoolExecutor thread;
  private volatile long generation;
  private final AtomicLong sceneFrame = new AtomicLong();

  // Counters for the `camera` control report.
  private final AtomicLong frameCount = new AtomicLong();
  private final AtomicLong imageCount = new AtomicLong();
  private final AtomicLong droppedCount = new AtomicLong();
  private final AtomicLong previewCount = new AtomicLong();
  private final AtomicInteger idLists = new AtomicInteger();
  private final AtomicInteger registered = new AtomicInteger();
  private final AtomicInteger announced = new AtomicInteger();
  private final AtomicInteger opens = new AtomicInteger();
  private final Map<String, String> outputs = Collections.synchronizedMap(new LinkedHashMap<>() {
    @Override protected boolean removeEldestEntry(Map.Entry<String, String> eldest) { return size() > 6; }
  });

  private Camera(Vm vm) {
    this.vm = vm;
    Options options = vm.framework.context.identity.camera();
    initialMode = options.mode();
    sizes = parseSizes(options.sizes());
    int maxW = 0, maxH = 0;
    for (int i = 0; i < sizes.length; i += 2) {
      maxW = Math.max(maxW, sizes[i]);
      maxH = Math.max(maxH, sizes[i + 1]);
    }
    width = maxW;
    height = maxH;
    loadInitialSource();
  }

  private void loadInitialSource() {
    if (initialMode.startsWith("fake=")) {
      String path = initialMode.substring(5);
      try (InputStream in = Files.newInputStream(Standby.path(path))) {
        String reply = image(path, in);
        if (reply.startsWith("error:")) {
          System.err.println("[apksim] camera: " + reply.substring(7) + "; showing the test pattern");
          frames = CameraFrames.PATTERN;
        }
      } catch (IOException e) {
        System.err.println("[apksim] camera: cannot read an image from " + path + "; showing the test pattern");
        frames = CameraFrames.PATTERN;
      }
    } else {
      frames = CameraFrames.PATTERN;
    }
  }

  static boolean enabled(Vm vm) { return vm.framework.context.identity.camera().enabled(); }
  static Camera of(Vm vm) { return vm.state(Camera.class, Camera::new); }

  Obj crop() { return Geometry.rect(vm, 0, 0, width, height); }

  static boolean capture(Vm vm, Intents intent) {
    if (!enabled(vm) || intent == null) return false;
    if (!"android.media.action.IMAGE_CAPTURE".equals(intent.action)) return false;
    if (intent.component != null && !APP.equals(intent.component)) return false;
    return intent.packageName == null || APP.pkg().equals(intent.packageName);
  }

  static Obj activityInfo(Vm vm) {
    Obj app = Beans.make(vm, "Landroid/content/pm/ApplicationInfo;", "packageName", APP.pkg(),
        "nonLocalizedLabel", "Camera", "enabled", 1, "flags", 1 | 0x800000);
    return Beans.make(vm, "Landroid/content/pm/ActivityInfo;", "packageName", APP.pkg(), "name", APP.name(),
        "exported", 1, "enabled", 1, "applicationInfo", app);
  }

  // ---------------------------------------------------------------- dispatching

  @FunctionalInterface
  private interface Dispatcher {
    void dispatch(Runnable action);
  }

  private Dispatcher fromHandler(Object handler, boolean requireLooper) {
    if (handler != null) return action -> Tasks.post(vm, handler, action);
    Obj looper = vm.framework.loopers.looper();
    if (looper == null) {
      if (requireLooper)
        throw new Vm.Thrown(new IllegalArgumentException("No handler given, and current thread has no looper!"));
      looper = vm.framework.loopers.mainLooper();
    }
    Obj target = looper;
    return action -> vm.framework.loopers.post(target, Tasks.of(action), 0);
  }

  private Dispatcher fromExecutor(Object executor) {
    if (executor == null) throw new Vm.Thrown(new IllegalArgumentException("executor must not be null"));
    return action -> Tasks.execute(vm, executor, action);
  }

  private static Vm.Thrown accessError(Vm vm, int reason, String message) {
    Obj ex = vm.allocate(ACCESS_EXCEPTION);
    Beans.set(ex, "reason", reason);
    Errors.call(vm, ACCESS_EXCEPTION, "<init>(Ljava/lang/String;)V", ex, new Object[]{message});
    return new Vm.Thrown(ex);
  }

  private boolean validId(String id) { return enabled(vm) && ("0".equals(id) || "1".equals(id)); }

  private String requireId(Object arg) {
    if (arg == null) throw new Vm.Thrown(new IllegalArgumentException("Camera id was null"));
    String id = (String) arg;
    if (!validId(id)) throw new Vm.Thrown(new IllegalArgumentException("Unknown camera ID " + id));
    return id;
  }

  // ---------------------------------------------------------------- platform dispatch

  static Object call(Vm vm, String owner, String method, Obj self, Object[] args) {
    String name = method.substring(0, method.indexOf('('));
    if (owner.equals(ACCESS_EXCEPTION)) return accessException(vm, method, name, self, args);
    if (owner.equals(EXTENSION)) return switch (name) {
      case "getSupportedExtensions" -> List.of();
      case "isPostviewAvailable", "isCaptureProcessProgressAvailable" -> 0;
      default -> Platform.MISSING;
    };
    if (owner.equals(CAPTURE_FAILURE)) return captureFailure(self, name);
    if (owner.equals(CameraMetadata.CHARACTERISTICS) || owner.equals(CameraMetadata.BUILDER) ||
        owner.equals(CameraMetadata.REQUEST) || owner.equals(CameraMetadata.RESULT) ||
        owner.equals(CameraMetadata.TOTAL) || owner.equals(P + "CameraMetadata;")) {
      if (method.equals("<init>()V")) return null;
      return self != null && self.data instanceof CameraMetadata meta ? meta.call(vm, self, name, args) : Platform.MISSING;
    }
    Camera camera = of(vm);
    if (owner.equals(MANAGER)) return camera.manager(method, name, args);
    if (owner.equals(DEVICE)) {
      if (method.equals("<init>()V")) return null;
      return self != null && self.data instanceof Device d ? camera.device(d, method, name, args) : Platform.MISSING;
    }
    if (owner.equals(SESSION)) {
      if (method.equals("<init>()V")) return null;
      return self != null && self.data instanceof Session s ? camera.session(s, method, name, args) : Platform.MISSING;
    }
    return Platform.MISSING;
  }

  private static Object accessException(Vm vm, String method, String name, Obj self, Object[] args) {
    if (name.equals("<init>")) {
      int reason = args.length > 0 && args[0] instanceof Integer i ? i : 3;
      Beans.set(self, "reason", reason);
      Object[] rest = args.length > 1 ? Arrays.copyOfRange(args, 1, args.length) : new Object[]{"CameraAccessException (" + reason + ")"};
      Errors.call(vm, ACCESS_EXCEPTION, "<init>(Ljava/lang/String;)V", self, rest);
      return null;
    }
    if (name.equals("getReason")) {
      Object r = Beans.value(self, "reason", "I");
      return r instanceof Integer i ? i : 3;
    }
    return Platform.MISSING;
  }

  private static Object captureFailure(Obj self, String name) {
    if (self == null || !(self.data instanceof Failure f)) return Platform.MISSING;
    return switch (name) {
      case "getRequest" -> f.request;
      case "getFrameNumber" -> f.frameNumber;
      case "getReason" -> f.reason;
      case "wasImageCaptured" -> 0;
      case "getSequenceId" -> f.sequenceId;
      case "getPhysicalCameraId" -> null;
      default -> Platform.MISSING;
    };
  }

  private record Failure(Obj request, int reason, int sequenceId, long frameNumber) {}

  // ---------------------------------------------------------------- CameraManager

  private Object manager(String method, String name, Object[] a) {
    switch (name) {
      case "getCameraIdList", "getCameraIdListNoLazy" -> {
        idLists.incrementAndGet();
        return enabled(vm) ? new String[]{"0", "1"} : new String[0];
      }
      case "getConcurrentCameraIds" -> { return Set.of(); }
      case "isConcurrentSessionConfigurationSupported" -> { return 0; }
      case "getCameraCharacteristics" -> {
        String id = requireId(a[0]);
        return characteristics.computeIfAbsent(id, k -> CameraMetadata.characteristics(this, k));
      }
      case "getCameraExtensionCharacteristics" -> {
        requireId(a[0]);
        return vm.allocate(EXTENSION);
      }
      case "isCameraDeviceSetupSupported" -> {
        requireId(a[0]);
        return 0;
      }
      case "registerAvailabilityCallback" -> {
        boolean exec = method.startsWith("registerAvailabilityCallback(Ljava/util/concurrent/Executor;");
        Object cb = exec ? a[1] : a[0];
        if (cb == null) throw new Vm.Thrown(new IllegalArgumentException("callback must not be null"));
        Dispatcher d = exec ? fromExecutor(a[0]) : fromHandler(a[1], false);
        registerAvailability(cb, d);
        return null;
      }
      case "unregisterAvailabilityCallback" -> {
        if (a[0] == null) throw new Vm.Thrown(new IllegalArgumentException("callback must not be null"));
        synchronized (availability) { availability.remove(a[0]); }
        return null;
      }
      case "registerTorchCallback", "unregisterTorchCallback" -> {
        if (a.length > 0 && a[0] == null) throw new Vm.Thrown(new IllegalArgumentException("argument must not be null"));
        return null;
      }
      case "setTorchMode" -> {
        String id = requireId(a[0]);
        throw accessError(vm, 3, "Camera " + id + " does not have a flash unit");
      }
      case "openCamera" -> {
        String id = requireId(a[0]);
        boolean exec = method.startsWith("openCamera(Ljava/lang/String;Ljava/util/concurrent/Executor;");
        Object cb = exec ? a[2] : a[1];
        if (cb == null) throw new Vm.Thrown(new IllegalArgumentException("callback must not be null"));
        Dispatcher d = exec ? fromExecutor(a[1]) : fromHandler(a[2], false);
        openCamera(id, cb, d);
        return null;
      }
      default -> { return Platform.MISSING; }
    }
  }

  private void registerAvailability(Object callback, Dispatcher dispatcher) {
    List<String> ids = new ArrayList<>();
    List<Boolean> busy = new ArrayList<>();
    synchronized (availability) {
      registered.incrementAndGet();
      if (availability.containsKey(callback)) return;
      availability.put(callback, dispatcher);
      if (enabled(vm)) {
        for (String id : new String[]{"0", "1"}) {
          ids.add(id);
          busy.add(open.containsKey(id));
        }
      }
    }
    for (int i = 0; i < ids.size(); i++) {
      String id = ids.get(i);
      boolean isOpen = busy.get(i);
      safeDispatch(dispatcher, () -> {
        announced.incrementAndGet();
        vm.call(callback, isOpen ? "onCameraUnavailable" : "onCameraAvailable", "(Ljava/lang/String;)V", id);
      });
    }
  }

  private void announce(Device device, boolean available) {
    String id = device.id;
    List<Map.Entry<Object, Dispatcher>> listeners;
    Device previous = null;
    synchronized (availability) {
      if (available) {
        if (!open.remove(id, device)) return;
      } else {
        // The direct onOpened callback closed this one and may already have opened its successor.
        if (device.closed && open.containsKey(id)) return;
        if (device.legacy != null && open.containsKey(id)) throw new Vm.Thrown(new RuntimeException("Camera already in use"));
        previous = open.put(id, device);
      }
      listeners = new ArrayList<>(availability.entrySet());
    }
    feed.changed();
    if (previous != null) {
      // Transfer ownership before disconnecting the old client. Its close cannot free the new owner.
      closeDevice(previous, true);
      return;
    }
    for (Map.Entry<Object, Dispatcher> e : listeners) {
      Object cb = e.getKey();
      safeDispatch(e.getValue(), () -> {
        announced.incrementAndGet();
        vm.call(cb, available ? "onCameraAvailable" : "onCameraUnavailable", "(Ljava/lang/String;)V", id);
      });
    }
  }

  private void checkPermission() {
    if (vm.framework.context.permission("android.permission.CAMERA") != 0)
      throw new Vm.Thrown(new SecurityException("validateClientPermissionsLocked: Permission Denial: can't use the camera"));
  }

  Obj openLegacy(int id) {
    String key = Integer.toString(id);
    if (!validId(key)) throw new Vm.Thrown(new RuntimeException("Unknown camera ID " + id));
    checkPermission();
    Obj peer = vm.allocate(LegacyCamera.TYPE);
    Device device = new Device(key, peer, null, fromHandler(null, false));
    peer.data = device.legacy;
    announce(device, false);
    opens.incrementAndGet();
    return peer;
  }

  private void openCamera(String id, Object callback, Dispatcher dispatcher) {
    checkPermission();
    Obj peer = vm.allocate(DEVICE);
    Device device = new Device(id, peer, callback, dispatcher);
    peer.data = device;
    opens.incrementAndGet();
    // Deliver onOpened first (a direct executor may close and even reopen inside onOpened), then announce.
    dispatcher.dispatch(() -> {
      if (!device.closed) vm.call(callback, "onOpened", "(" + DEVICE + ")V", peer);
    });
    announce(device, false);
    if (device.closed) announce(device, true);
  }

  // ---------------------------------------------------------------- CameraDevice

  final class Device {
    final String id;
    final LegacyCamera legacy;
    final Obj peer;
    final Object callback;
    final Dispatcher dispatcher;
    volatile boolean closed;
    final Set<Session> sessions = Collections.newSetFromMap(new IdentityHashMap<>());
    final Set<Session> active = Collections.newSetFromMap(new IdentityHashMap<>());
    long creations;
    Sequence repeating;
    final ArrayDeque<Sequence> singles = new ArrayDeque<>();
    long frameNumber;
    long lastTimestamp;

    Device(String id, Obj peer, Object callback, Dispatcher dispatcher) {
      this.id = id;
      this.peer = peer;
      this.callback = callback;
      this.dispatcher = dispatcher;
      legacy = callback == null ? new LegacyCamera(Camera.this, this) : null;
    }

    void post(Runnable action) { safeDispatch(dispatcher, action); }
    void release() { closeDevice(this, false); }

    void streaming(boolean on) {
      if (on) {
        activeDevices.add(this);
        startThread();
      } else activeDevices.remove(this);
    }

    void checkOpen() {
      if (closed) throw new Vm.Thrown(new IllegalStateException("CameraDevice was already closed"));
    }

    long replaceSessions() {
      List<Session> old;
      long creation;
      synchronized (this) {
        creation = ++creations;
        old = new ArrayList<>(sessions);
        sessions.clear();
      }
      for (Session s : old) closeSession(s);
      return creation;
    }
  }

  private Object device(Device d, String method, String name, Object[] a) {
    switch (name) {
      case "getId" -> { return d.id; }
      case "createCaptureRequest" -> {
        d.checkOpen();
        return CameraMetadata.builder(this, d.id, (int) a[0]);
      }
      case "createCaptureSession" -> {
        d.checkOpen();
        if (method.equals("createCaptureSession(" + P + "params/SessionConfiguration;)V")) {
          Obj config = (Obj) Objects.requireNonNull(a[0]);
          Object configs = vm.call(config, "getOutputConfigurations", "()Ljava/util/List;");
          Object executor = vm.call(config, "getExecutor", "()Ljava/util/concurrent/Executor;");
          Object cb = vm.call(config, "getStateCallback", "()" + P + "CameraCaptureSession$StateCallback;");
          createSession(d, surfacesFromConfigs(configs), cb, fromExecutor(executor));
        } else {
          Set<Obj> outputs = surfacesFromList(a[0]);
          createSession(d, outputs, a[1], fromHandler(a[2], false));
        }
        return null;
      }
      case "createCaptureSessionByOutputConfigurations" -> {
        d.checkOpen();
        createSession(d, surfacesFromConfigs(a[0]), a[1], fromHandler(a[2], false));
        return null;
      }
      case "isSessionConfigurationSupported" -> {
        d.checkOpen();
        if (a[0] == null) throw new Vm.Thrown(new IllegalArgumentException("SessionConfiguration must not be null"));
        int type = (int) vm.call(a[0], "getSessionType", "()I");
        return type == 0 ? 1 : 0; // SESSION_REGULAR
      }
      case "setCameraAudioRestriction" -> { d.checkOpen(); return null; }
      case "getCameraAudioRestriction" -> { d.checkOpen(); return 0; }
      case "close" -> { closeDevice(d, false); return null; }
      default -> { return Platform.MISSING; }
    }
  }

  private Set<Obj> surfacesFromList(Object list) {
    if (list == null) throw new Vm.Thrown(new IllegalArgumentException("outputs must not be null"));
    List<?> elements = vm.bridge.elements(list, Object.class);
    if (elements.isEmpty()) throw new Vm.Thrown(new IllegalArgumentException("outputs must not be empty"));
    Set<Obj> set = new LinkedHashSet<>();
    for (Object item : elements) {
      if (!(item instanceof Obj o)) throw new Vm.Thrown(new IllegalArgumentException("Surface must not be null"));
      set.add(o);
    }
    return set;
  }

  private Set<Obj> surfacesFromConfigs(Object list) {
    if (list == null) throw new Vm.Thrown(new IllegalArgumentException("outputConfigurations must not be null"));
    List<?> configs = vm.bridge.elements(list, Object.class);
    if (configs.isEmpty()) throw new Vm.Thrown(new IllegalArgumentException("outputConfigurations must not be empty"));
    Set<Obj> set = new LinkedHashSet<>();
    for (Object oc : configs) {
      Object surfaces = vm.call(oc, "getSurfaces", "()Ljava/util/List;");
      List<?> items = vm.bridge.elements(surfaces, Object.class);
      if (items.isEmpty()) return null; // deferred output configuration
      for (Object s : items) {
        if (!(s instanceof Obj o)) return null;
        set.add(o);
      }
    }
    return set;
  }

  private void createSession(Device d, Set<Obj> outputs, Object callback, Dispatcher dispatcher) {
    if (callback == null) throw new Vm.Thrown(new IllegalArgumentException("callback must not be null"));
    long creation = d.replaceSessions();
    Obj peer = vm.allocate(SESSION);
    Session s = new Session(d, peer, outputs, callback, dispatcher);
    peer.data = s;
    dispatcher.dispatch(() -> {
      boolean keep;
      synchronized (d) {
        keep = !d.closed && creation == d.creations;
        if (keep) d.sessions.add(s);
      }
      if (!keep) {
        closeSession(s);
        return;
      }
      vm.call(callback, "onConfigured", "(" + SESSION + ")V", peer);
    });
  }

  private void closeDevice(Device d, boolean disconnected) {
    List<Session> old;
    synchronized (d) {
      if (d.closed) return;
      d.closed = true;
      d.creations++;
      old = new ArrayList<>(d.sessions);
      d.sessions.clear();
    }
    activeDevices.remove(d);
    for (Session s : old) closeSession(s);
    if (d.legacy != null) d.legacy.close(disconnected);
    announce(d, true);
    if (d.legacy == null) d.post(() ->
        vm.call(d.callback, disconnected ? "onDisconnected" : "onClosed", "(" + DEVICE + ")V", d.peer));
  }

  // ---------------------------------------------------------------- CameraCaptureSession

  private final class Session {
    final Device device;
    final Obj peer;
    final Set<Obj> outputs;
    /** What each output draws into: the app may release its Surface, or return it through a Parcel, while the session runs. Until it closes. */
    private final Map<Obj, GuestSurface> producers = Collections.synchronizedMap(new java.util.IdentityHashMap<>());
    final Object callback;
    final Dispatcher dispatcher;
    volatile boolean closed;

    Session(Device device, Obj peer, Set<Obj> outputs, Object callback, Dispatcher dispatcher) {
      this.device = device;
      this.peer = peer;
      this.outputs = outputs == null ? null : Collections.synchronizedSet(new LinkedHashSet<>(outputs));
      this.callback = callback;
      this.dispatcher = dispatcher;
      if (outputs != null) for (Obj o : outputs) producer(o);
    }

    void add(Obj output) { outputs.add(output); producer(output); }

    /** Null for a Surface released before the session had it. */
    GuestSurface producer(Obj output) {
      synchronized (producers) {
        if (producers.containsKey(output)) return producers.get(output);
        GuestSurface s = output.data instanceof GuestSurface g ? g : null;
        producers.put(output, s);
        return s;
      }
    }
  }

  private static final class Sequence {
    final Session session;
    final List<Obj> requests;
    final Object callback;
    final Dispatcher dispatcher;
    final int id;
    final boolean repeating;
    int next;
    long lastFrame = -1;

    Sequence(Session session, List<Obj> requests, Object callback, Dispatcher dispatcher, int id, boolean repeating) {
      this.session = session;
      this.requests = requests;
      this.callback = callback;
      this.dispatcher = dispatcher;
      this.id = id;
      this.repeating = repeating;
    }
  }

  private Object session(Session s, String method, String name, Object[] a) {
    switch (name) {
      case "getDevice" -> { return s.device.peer; }
      case "isReprocessable" -> { return 0; }
      case "getInputSurface" -> { return null; }
      case "prepare" -> {
        Obj surface = (Obj) Objects.requireNonNull(a[0]);
        safeDispatch(s.dispatcher, () -> vm.call(s.callback, "onSurfacePrepared", "(" + SESSION + GuestSurface.SURFACE + ")V", s.peer, surface));
        return null;
      }
      case "finalizeOutputConfigurations" -> {
        if (s.outputs != null && a[0] != null) {
          for (Object oc : vm.bridge.elements(a[0], Object.class)) {
            for (Object sf : vm.bridge.elements(vm.call(oc, "getSurfaces", "()Ljava/util/List;"), Object.class)) {
              if (sf instanceof Obj o) s.add(o);
            }
          }
        }
        return null;
      }
      case "updateOutputConfiguration" -> {
        if (s.outputs != null && a[0] != null) {
          for (Object sf : vm.bridge.elements(vm.call(a[0], "getSurfaces", "()Ljava/util/List;"), Object.class)) {
            if (sf instanceof Obj o) s.add(o);
          }
        }
        return null;
      }
      case "capture" -> { return submit(s, listOfOne(a[0]), a[1], a[1] == null ? null : fromHandler(a[2], true), false); }
      case "captureSingleRequest" -> { return submit(s, listOfOne(a[0]), a[2], a[2] == null ? null : fromExecutor(a[1]), false); }
      case "setRepeatingRequest" -> { return submit(s, listOfOne(a[0]), a[1], a[1] == null ? null : fromHandler(a[2], true), true); }
      case "setSingleRepeatingRequest" -> { return submit(s, listOfOne(a[0]), a[2], a[2] == null ? null : fromExecutor(a[1]), true); }
      case "captureBurst" -> { return submit(s, requestList(a[0]), a[1], a[1] == null ? null : fromHandler(a[2], true), false); }
      case "captureBurstRequests" -> { return submit(s, requestList(a[0]), a[2], a[2] == null ? null : fromExecutor(a[1]), false); }
      case "setRepeatingBurst" -> { return submit(s, requestList(a[0]), a[1], a[1] == null ? null : fromHandler(a[2], true), true); }
      case "setRepeatingBurstRequests" -> { return submit(s, requestList(a[0]), a[2], a[2] == null ? null : fromExecutor(a[1]), true); }
      case "stopRepeating" -> { stopRepeating(s); return null; }
      case "abortCaptures" -> { abortSession(s); return null; }
      case "close" -> { closeSession(s); return null; }
      default -> { return Platform.MISSING; }
    }
  }

  private static List<Obj> listOfOne(Object req) {
    if (!(req instanceof Obj o)) throw new Vm.Thrown(new IllegalArgumentException("request must not be null"));
    return List.of(o);
  }

  private List<Obj> requestList(Object list) {
    if (list == null) throw new Vm.Thrown(new IllegalArgumentException("Requests must not be null"));
    List<?> elements = vm.bridge.elements(list, Object.class);
    if (elements.isEmpty()) throw new Vm.Thrown(new IllegalArgumentException("Requests must have at least one element"));
    List<Obj> out = new ArrayList<>(elements.size());
    for (Object item : elements) {
      if (!(item instanceof Obj o)) throw new Vm.Thrown(new IllegalArgumentException("request must not be null"));
      out.add(o);
    }
    return out;
  }

  private int submit(Session s, List<Obj> requests, Object callback, Dispatcher dispatcher, boolean repeating) {
    synchronized (s) {
      if (s.closed) throw new Vm.Thrown(new IllegalStateException("Session has been closed; further changes are illegal."));
      s.device.checkOpen();
      for (Obj r : requests) {
        if (!(r.data instanceof CameraMetadata meta))
          throw new Vm.Thrown(new IllegalArgumentException("Invalid CaptureRequest"));
        meta.validate(s.device.id, s.outputs);
        for (Obj target : meta.targets) s.producer(target); // the outputs of a deferred configuration
      }
      Sequence seq = new Sequence(s, requests, callback, dispatcher, sequences.incrementAndGet(), repeating);
      Device d = s.device;
      Sequence ended = null;
      synchronized (d) {
        d.sessions.add(s);
        if (repeating) {
          ended = d.repeating;
          d.repeating = seq;
        } else {
          d.singles.add(seq);
        }
      }
      activeDevices.add(d);
      if (ended != null) endSequence(ended);
      startThread();
      return seq.id;
    }
  }

  private void stopRepeating(Session s) {
    Device d = s.device;
    Sequence ended = null;
    synchronized (d) {
      if (d.repeating != null && d.repeating.session == s) {
        ended = d.repeating;
        d.repeating = null;
      }
    }
    if (ended != null) endSequence(ended);
    onCameraThread(() -> updateStates(d));
  }

  private void abortSession(Session s) {
    stopRepeating(s);
    Device d = s.device;
    List<Sequence> dropped = new ArrayList<>();
    synchronized (d) {
      d.singles.removeIf(seq -> seq.session == s && dropped.add(seq));
    }
    for (Sequence seq : dropped) endSequence(seq);
    onCameraThread(() -> updateStates(d));
  }

  private void closeSession(Session s) {
    synchronized (s) {
      if (s.closed) return;
      s.closed = true;
    }
    abortSession(s);
    awaitCameraThread();
    s.producers.clear();
    safeDispatch(s.dispatcher, () -> vm.call(s.callback, "onClosed", "(" + SESSION + ")V", s.peer));
  }

  private void updateStates(Device d) {
    List<Runnable> calls = new ArrayList<>();
    synchronized (d) {
      Set<Session> busy = Collections.newSetFromMap(new IdentityHashMap<>());
      if (d.repeating != null) busy.add(d.repeating.session);
      for (Sequence seq : d.singles) busy.add(seq.session);
      for (Session s : busy) if (d.active.add(s)) calls.add(() -> tellState(s, true));
      for (Iterator<Session> it = d.active.iterator(); it.hasNext(); ) {
        Session s = it.next();
        if (busy.contains(s)) continue;
        it.remove();
        calls.add(() -> tellState(s, false));
      }
    }
    for (Runnable r : calls) r.run();
  }

  private void tellState(Session s, boolean active) {
    if (s.closed) return;
    safeDispatch(s.dispatcher, () -> {
      if (s.closed) return;
      vm.call(s.callback, active ? "onActive" : "onReady", "(" + SESSION + ")V", s.peer);
    });
  }

  private void endSequence(Sequence seq) {
    onCameraThread(() -> {
      if (seq.callback == null || seq.dispatcher == null) return;
      long last = seq.lastFrame;
      if (last >= 0) {
        safeDispatch(seq.dispatcher, () -> vm.call(seq.callback, "onCaptureSequenceCompleted",
            "(" + SESSION + "IJ)V", seq.session.peer, seq.id, last));
      } else {
        safeDispatch(seq.dispatcher, () -> vm.call(seq.callback, "onCaptureSequenceAborted",
            "(" + SESSION + "I)V", seq.session.peer, seq.id));
      }
    });
  }

  private void safeDispatch(Dispatcher d, Runnable action) {
    if (d == null || vm.threads.closed) return;
    try {
      d.dispatch(() -> {
        if (vm.threads.closed) return;
        action.run();
      });
    } catch (RejectedExecutionException ignored) {
      // Guest executor shut down.
    }
  }

  // ---------------------------------------------------------------- frame loop

  private synchronized void startThread() {
    if (thread != null || vm.threads.closed) return;
    ScheduledThreadPoolExecutor exec = new ScheduledThreadPoolExecutor(1, r -> {
      Thread th = new Thread(r, "apksim-camera");
      th.setDaemon(true);
      return th;
    });
    try {
      vm.threads.track(exec);
    } catch (RejectedExecutionException e) {
      exec.shutdownNow();
      return;
    }
    long gen = generation;
    exec.scheduleAtFixedRate(() -> tick(gen), 0, PERIOD, TimeUnit.NANOSECONDS);
    thread = exec;
  }

  private void onCameraThread(Runnable r) {
    for (int attempt = 0; attempt < 2; attempt++) {
      ScheduledThreadPoolExecutor exec = thread;
      if (exec == null) {
        startThread();
        exec = thread;
      }
      if (exec == null) return;
      try {
        exec.execute(r);
        return;
      } catch (RejectedExecutionException ignored) {
        // Stopped while idle or resetting; retry once.
      }
    }
  }

  private void awaitCameraThread() {
    ScheduledThreadPoolExecutor exec = thread;
    if (exec == null || Thread.currentThread().getName().equals("apksim-camera")) return;
    try {
      exec.submit(() -> {}).get(1, TimeUnit.SECONDS);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    } catch (Exception ignored) {
      // Stopped or timed out.
    }
  }

  private synchronized void stopIfIdle(long gen) {
    if (gen != generation || !activeDevices.isEmpty() || thread == null) return;
    thread.shutdown();
    thread = null;
  }

  private void tick(long gen) {
    try {
      if (gen != generation || vm.threads.closed) return;
      long now = vm.framework.nowNanos();
      int rotation = vm.framework.rotation;
      CameraFrames source = seen();
      for (Device d : activeDevices) {
        if (d.closed) {
          activeDevices.remove(d);
          continue;
        }
        if (d.legacy != null) {
          long time = Math.max(now, d.lastTimestamp + 1);
          d.lastTimestamp = time;
          switch (d.legacy.frame(source, rotation, sceneFrame.incrementAndGet(), time)) {
            case IDLE -> { continue; }
            case PREVIEW -> previewCount.incrementAndGet();
            case JPEG -> imageCount.incrementAndGet();
          }
          frameCount.incrementAndGet();
          continue;
        }
        updateStates(d);
        Sequence seq;
        Obj request;
        boolean lastOfSequence = false;
        long frameNumber, timestamp;
        synchronized (d) {
          seq = d.singles.peek();
          if (seq != null) {
            request = seq.requests.get(seq.next++);
            if (seq.next == seq.requests.size()) {
              d.singles.poll();
              lastOfSequence = true;
            }
          } else if (d.repeating != null) {
            seq = d.repeating;
            request = seq.requests.get(seq.next++ % seq.requests.size());
          } else {
            continue;
          }
          frameNumber = d.frameNumber++;
          timestamp = Math.max(now, d.lastTimestamp + 1);
          d.lastTimestamp = timestamp;
          seq.lastFrame = frameNumber;
        }
        deliverFrame(gen, d, seq, request, source, rotation, frameNumber, timestamp, lastOfSequence);
        updateStates(d);
      }
      if (activeDevices.isEmpty()) stopIfIdle(gen);
    } catch (Throwable t) {
      if (!vm.threads.closed) System.err.println("[apksim] camera: " + t);
    }
  }

  private void deliverFrame(long gen, Device d, Sequence seq, Obj request, CameraFrames source,
      int rotation, long frameNumber, long timestamp, boolean lastOfSequence) {
    long n = sceneFrame.incrementAndGet();
    frameCount.incrementAndGet();
    Session session = seq.session;
    if (seq.callback != null && seq.dispatcher != null) {
      safeDispatch(seq.dispatcher, () -> vm.call(seq.callback, "onCaptureStarted",
          "(" + SESSION + CameraMetadata.REQUEST + "JJ)V", session.peer, request, timestamp, frameNumber));
    }
    CameraMetadata meta = (CameraMetadata) request.data;
    boolean front = d.id.equals("1");
    for (Obj target : meta.targets) {
      if (gen != generation || vm.threads.closed) return;
      GuestSurface surface = session.producer(target);
      if (surface == null) continue;
      try {
        boolean delivered = source.deliver(surface, meta, front, rotation, n, timestamp);
        if (surface.reader != null) {
          outputs.put("reader@" + Integer.toHexString(System.identityHashCode(surface.reader)),
              formatName(surface.readerFormat) + " " + surface.width() + "x" + surface.height());
          if (delivered) imageCount.incrementAndGet(); else droppedCount.incrementAndGet();
        } else if (surface.watched || surface.standaloneTexture) {
          outputs.put("preview@" + Integer.toHexString(System.identityHashCode(surface)),
              surface.width() + "x" + surface.height());
          if (delivered) previewCount.incrementAndGet(); else droppedCount.incrementAndGet();
        } else {
          outputs.put("encoder@" + Integer.toHexString(System.identityHashCode(surface)),
              surface.width() + "x" + surface.height());
          if (!delivered) droppedCount.incrementAndGet();
        }
      } catch (RuntimeException ex) {
        if (!vm.threads.closed) System.err.println("[apksim] camera: a frame for " + target + ": " + ex);
      }
    }
    if (gen != generation || vm.threads.closed) return;
    Obj total = CameraMetadata.result(vm, request, frameNumber, seq.id, timestamp);
    if (seq.callback != null && seq.dispatcher != null) {
      safeDispatch(seq.dispatcher, () -> vm.call(seq.callback, "onCaptureCompleted",
          "(" + SESSION + CameraMetadata.REQUEST + CameraMetadata.TOTAL + ")V", session.peer, request, total));
      if (lastOfSequence) {
        safeDispatch(seq.dispatcher, () -> vm.call(seq.callback, "onCaptureSequenceCompleted",
            "(" + SESSION + "IJ)V", session.peer, seq.id, frameNumber));
      }
    }
  }

  private static String formatName(int format) {
    return switch (format) {
      case 1 -> "RGBA_8888";
      case 2 -> "RGBX_8888";
      case 4 -> "RGB_565";
      case 34 -> "PRIVATE";
      case 35 -> "YUV_420_888";
      case 256 -> "JPEG";
      default -> "format(" + format + ")";
    };
  }

  // ---------------------------------------------------------------- lifecycle & control

  void destroy(Screen screen) {
    if (vm.framework.finished() && vm.instrumentation == null) stopThread();
  }

  void reset() {
    stopThread();
    List<Device> left;
    synchronized (availability) {
      left = new ArrayList<>(open.values());
    }
    activeDevices.clear();
    outputs.clear();
    for (Device d : left) {
      synchronized (d) {
        d.closed = true;
        d.creations++;
        d.sessions.clear();
        d.active.clear();
        d.repeating = null;
        d.singles.clear();
      }
      if (d.legacy != null) d.legacy.close(false);
      try {
        announce(d, true);
      } catch (RuntimeException ignored) {
        // Callback's executor may already have stopped.
      }
    }
    frames = CameraFrames.PATTERN;
    feed.changed();
    idLists.set(0);
    registered.set(0);
    announced.set(0);
    opens.set(0);
    frameCount.set(0);
    imageCount.set(0);
    droppedCount.set(0);
    previewCount.set(0);
  }

  private void stopThread() {
    ScheduledThreadPoolExecutor exec;
    synchronized (this) {
      generation++;
      exec = thread;
      thread = null;
    }
    if (exec != null) {
      exec.shutdownNow();
      try { exec.awaitTermination(2, TimeUnit.SECONDS); }
      catch (InterruptedException e) { Thread.currentThread().interrupt(); }
    }
  }

  /** `camerawatch`: the connection's pictures are what the cameras see until it ends, or the app does. */
  void serve(Socket socket, Reader in, PrintWriter out) {
    programs.add(socket);
    try {
      if (closed) out.println("error: camerawatch: the app is restarting");
      else feed.serve(() -> line(in), out);
    } finally {
      programs.remove(socket);
    }
  }

  /** A line that is too long comes cut off, as a wrong one, and not as the connection's end. */
  private static String line(Reader in) throws IOException {
    StringBuilder b = new StringBuilder();
    for (int c; (c = in.read()) != -1; ) {
      if (c == '\n') return b.toString();
      if (b.length() <= CameraFeed.LINE_MAX) b.append((char) c);
    }
    return null;
  }

  @Override public void close() {
    closed = true;
    for (Socket program : programs) {
      try { program.close(); } catch (IOException ignored) {}
    }
  }

  private String state() {
    synchronized (availability) {
      return frames == OFF ? CameraFeed.IDLE : CameraFeed.open(open.containsKey("0"), open.containsKey("1"));
    }
  }

  private static CameraFrames sent(byte[] bytes) throws IOException {
    try (var in = new javax.imageio.stream.MemoryCacheImageInputStream(new ByteArrayInputStream(bytes))) {
      var readers = ImageIO.getImageReaders(in);
      if (!readers.hasNext()) return null;
      var reader = readers.next();
      try {
        reader.setInput(in, true, true);
        CameraFeed.checkSize(reader.getWidth(0), reader.getHeight(0));
        return new CameraFrames("program", reader.read(0), null);
      } finally {
        reader.dispose();
      }
    }
  }

  private CameraFrames seen() {
    CameraFrames own = frames, sent = own == OFF ? null : feed.see(picture -> picture);
    return sent == null ? own : sent;
  }

  String image(String path, InputStream in) {
    if (!enabled(vm)) return "error: no camera (launch with --camera fake)";
    try {
      BufferedImage img = ImageIO.read(in);
      if (img == null) return "error: cannot read an image from " + path;
      frames = new CameraFrames("image " + path, img, null);
      feed.changed();
      return "camera: image " + path;
    } catch (IOException e) {
      return "error: cannot read an image from " + path;
    }
  }

  /** One picture as a bitmap, as wide or high as the device is held. */
  Obj still() {
    CameraFrames seen = seen();
    if (seen.image() != null) return Bitmaps.peer(vm, seen.render(seen.image().getWidth(), seen.image().getHeight(), 0, false, 0));
    int[] size = sizes;
    boolean tall = vm.framework.height >= vm.framework.width;
    return Bitmaps.peer(vm, seen.render(tall ? size[1] : size[0], tall ? size[0] : size[1], 0, false, frameCount.incrementAndGet()));
  }

  String command(String arg) {
    if (!enabled(vm)) return "error: no camera (launch with --camera fake)";
    String trimmed = arg == null ? "" : arg.trim();
    if (trimmed.isEmpty()) return "camera " + report();
    if (trimmed.equals("pattern")) {
      frames = CameraFrames.PATTERN;
      feed.changed();
      return "camera: test pattern";
    }
    if (trimmed.equals("off")) {
      frames = OFF;
      feed.changed();
      return "camera: off (black frames)";
    }
    if (trimmed.equals("image")) return "error: usage: camera image PATH";
    if (trimmed.startsWith("image ")) {
      String path = trimmed.substring(6).trim();
      if (path.isEmpty()) return "error: usage: camera image PATH";
      try (InputStream in = Files.newInputStream(Standby.path(path))) {
        return image(path, in);
      } catch (IOException e) {
        return "error: cannot read an image from " + path;
      }
    }
    if (trimmed.startsWith("disconnect ")) {
      String id = trimmed.substring(11).trim();
      Device d;
      synchronized (availability) { d = open.get(id); }
      if (d == null) return "error: camera " + id + " is not open";
      closeDevice(d, true);
      return "camera: disconnected " + id;
    }
    if (trimmed.startsWith("error ")) {
      String[] parts = trimmed.substring(6).trim().split("\\s+");
      if (parts.length < 1 || parts[0].isEmpty()) return "error: usage: camera error ID [CODE]";
      String id = parts[0];
      int code = 4; // ERROR_CAMERA_DEVICE
      if (parts.length > 1) {
        try { code = Integer.parseInt(parts[1]); }
        catch (NumberFormatException e) { return "error: usage: camera error ID [CODE]"; }
      }
      Device d;
      synchronized (availability) { d = open.get(id); }
      if (d == null) return "error: camera " + id + " is not open";
      int errorCode = code;
      if (d.legacy != null) d.legacy.error(errorCode);
      else safeDispatch(d.dispatcher, () -> vm.call(d.callback, "onError", "(" + DEVICE + "I)V", d.peer, errorCode));
      return "camera: error " + id + " " + errorCode;
    }
    return "error: usage: camera [pattern|image PATH|off]";
  }

  private String report() {
    int openCount = 0, streaming = 0;
    List<String> openIds;
    int cbCount;
    synchronized (availability) {
      openIds = new ArrayList<>(open.keySet());
      cbCount = availability.size();
      for (Device d : open.values()) {
        if (d.closed) continue;
        openCount++;
        synchronized (d) { if (d.repeating != null || d.legacy != null && d.legacy.previewing) streaming++; }
      }
    }
    StringBuilder sz = new StringBuilder();
    for (int i = 0; i < sizes.length; i += 2) {
      if (sz.length() > 0) sz.append(' ');
      sz.append(sizes[i]).append('x').append(sizes[i + 1]);
    }
    return "source " + frames.source() + (seen() != frames ? ", but sees what a program sends (camerawatch)" : "") + ", 30 fps | sizes " + sz
        + " | devices " + openCount + " streaming " + streaming
        + " | frames " + frameCount.get() + " images " + imageCount.get()
        + " dropped " + droppedCount.get() + " previews " + previewCount.get()
        + " | outputs " + new ArrayList<>(outputs.values())
        + " | manager: idLists " + idLists.get() + " availabilityCallbacks " + cbCount
        + " (registered " + registered.get() + ") announced " + announced.get()
        + " opens " + opens.get() + " open " + openIds;
  }
}
