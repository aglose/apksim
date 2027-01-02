package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile;
import java.awt.Color;
import java.awt.Graphics2D;
import java.awt.image.BufferedImage;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.*;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;
import javax.imageio.ImageIO;

/** Camera2 manager, characteristics, capture sessions, frame delivery, controls, and test reset. */
public final class CameraTest {
  private static final String LEGACY = LegacyCamera.TYPE, PARAMS = CameraParameters.TYPE;
  private static final String CM = Camera.P + "CameraManager;";
  private static final String CHARS = Camera.P + "CameraCharacteristics;";
  private static final String DEV = Camera.P + "CameraDevice;";
  private static final String DEV_CB = Camera.P + "CameraDevice$StateCallback;";
  private static final String SESS = Camera.P + "CameraCaptureSession;";
  private static final String SESS_CB = Camera.P + "CameraCaptureSession$StateCallback;";
  private static final String CAP_CB = Camera.P + "CameraCaptureSession$CaptureCallback;";
  private static final String AVAIL_CB = Camera.P + "CameraManager$AvailabilityCallback;";
  private static final String REQ = Camera.P + "CaptureRequest;";
  private static final String BUILDER = Camera.P + "CaptureRequest$Builder;";
  private static final String RES = Camera.P + "CaptureResult;";
  private static final String TOTAL = Camera.P + "TotalCaptureResult;";
  private static final String READER = "Landroid/media/ImageReader;";
  private static final String IMAGE = "Landroid/media/Image;";
  private static final String EXEC = "Ljava/util/concurrent/Executor;";

  private static void check(boolean ok, String what) {
    if (!ok) throw new AssertionError(what);
  }

  private static Obj directExecutor() {
    Obj exec = new Obj(EXEC);
    exec.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("execute(Ljava/lang/Runnable;)V"); }
      public Object call(Vm vm, String key, Object[] words) {
        vm.call(Vm.ref(words[1]), "run", "()V");
        return null;
      }
    };
    return exec;
  }

  private static Obj deviceCallback(AtomicReference<Obj> opened, List<String> events) {
    Obj cb = new Obj(DEV_CB);
    cb.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("on"); }
      public Object call(Vm vm, String key, Object[] words) {
        if (key.startsWith("onOpened(")) opened.set((Obj) Vm.ref(words[1]));
        else if (key.startsWith("onDisconnected(")) events.add("disconnected");
        else if (key.startsWith("onClosed(")) events.add("closed");
        else if (key.startsWith("onError(")) events.add("error:" + words[2]);
        return null;
      }
    };
    return cb;
  }

  private static Obj availabilityCallback(List<String> events) {
    Obj cb = new Obj(AVAIL_CB);
    cb.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onCamera"); }
      public Object call(Vm vm, String key, Object[] words) {
        if (key.startsWith("onCameraAvailable(")) events.add("available " + Vm.ref(words[1]));
        else if (key.startsWith("onCameraUnavailable(")) events.add("unavailable " + Vm.ref(words[1]));
        return null;
      }
    };
    return cb;
  }

  private static void testOptionsValidation() {
    for (String bad : List.of("on", "true", "")) {
      try {
        new Camera.Options(bad, null);
        throw new AssertionError("accepted bad mode " + bad);
      } catch (IllegalArgumentException expected) {}
    }
    for (String bad : List.of("bad", "10x10", "9000x1000", "640x480,")) {
      try {
        new Camera.Options("fake", bad);
        throw new AssertionError("accepted bad sizes " + bad);
      } catch (IllegalArgumentException expected) {}
    }
    List<String> args = new ArrayList<>();
    new Camera.Options("fake", "640x480,1440x1080").appendTo(args);
    check(args.equals(List.of("--camera", "fake", "--camera-sizes", "640x480,1440x1080")), "appendTo: " + args);
  }

  private static void testOffMode() {
    Vm vm = new Vm(List.of(), "fixture");
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      Object pm = vm.framework.context.instance(Packages.PM);
      check((int) vm.call(pm, "hasSystemFeature", "(Ljava/lang/String;)Z", "android.hardware.camera.any") == 0, "no feature");
      Object cm = vm.framework.context.instance(CM);
      String[] ids = (String[]) vm.call(cm, "getCameraIdList", "()[Ljava/lang/String;");
      check(ids.length == 0, "empty id list");
      check((int) vm.callStatic(LEGACY, "getNumberOfCameras", "()I") == 0, "no legacy cameras");
      check(vm.callStatic(LEGACY, "open", "()" + LEGACY) == null, "no default camera");
      check((int) vm.callStatic("Landroid/media/CamcorderProfile;", "hasProfile", "(II)Z", 0, 1) == 0, "no profile");
      check(Camera.of(vm).command("").startsWith("error:"), "camera command fails when off");
      try {
        vm.call(cm, "getCameraCharacteristics", "(Ljava/lang/String;)" + CHARS, "0");
        throw new AssertionError("characteristics without camera");
      } catch (Vm.Thrown t) {
        check(t.value instanceof IllegalArgumentException, "expected IAE");
      }
    }
  }

  /** Releases the app's own Surface, whose producer goes on in the one read from the parcel. */
  private static void returned(Vm vm, Obj surface) {
    Object parcel = vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
    vm.call(surface, "writeToParcel", "(" + Parcels.TYPE + "I)V", parcel, 1); // PARCELABLE_WRITE_RETURN_VALUE
    vm.call(parcel, "recycle", "()V");
    check((int) vm.call(surface, "isValid", "()Z") == 0, "the returned Surface is released");
  }

  private static void testLegacyControls() throws Exception {
    var manifest = Apk.read(Path.of("testapks/legacy-camera-fixture/legacy-camera-fixture.apk")).manifest();
    Vm vm = new Vm(List.of(), manifest.packageName());
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      vm.framework.manifest = manifest;
      new DeviceIdentity(List.of(), List.of(), null, new Camera.Options("fake", "64x48")).initialize(vm);
      try {
        vm.callStatic(LEGACY, "open", "()" + LEGACY);
        throw new AssertionError("legacy open without CAMERA");
      } catch (Vm.Thrown t) { check(t.value instanceof SecurityException, "expected SecurityException"); }
      vm.framework.context.permissions.installGrants();
      Object manager = vm.framework.context.instance(CM);
      List<String> events = new CopyOnWriteArrayList<>();
      vm.call(manager, "registerAvailabilityCallback", "(" + EXEC + AVAIL_CB + ")V", directExecutor(), availabilityCallback(events));
      Obj legacy = (Obj) vm.callStatic(LEGACY, "open", "(I)" + LEGACY, 1);
      check(events.equals(List.of("available 0", "available 1", "unavailable 1")), "legacy availability " + events);
      try {
        vm.callStatic(LEGACY, "open", "(I)" + LEGACY, 1);
        throw new AssertionError("duplicate open");
      } catch (Vm.Thrown t) { check(t.value instanceof RuntimeException, "expected camera busy"); }
      Object p = vm.call(legacy, "getParameters", "()" + PARAMS);
      String flat = (String) vm.call(p, "flatten", "()Ljava/lang/String;");
      vm.call(p, "setPreviewSize", "(II)V", 100000, 100000);
      try {
        vm.call(legacy, "setParameters", "(" + PARAMS + ")V", p);
        throw new AssertionError("unlisted preview size");
      } catch (Vm.Thrown t) { check(t.value instanceof RuntimeException, "expected invalid size"); }
      vm.call(p, "unflatten", "(Ljava/lang/String;)V", flat);
      vm.call(legacy, "setParameters", "(" + PARAMS + ")V", p);

      Camera camera = Camera.of(vm);
      camera.command("off");
      GuestSurface display = new GuestSurface(vm);
      display.follow(32, 24);
      vm.call(legacy, "setPreviewDisplay", "(" + GuestSurface.HOLDER + ")V", display.holder);
      returned(vm, display.surface); // the preview goes on
      List<Integer> errors = new ArrayList<>();
      List<byte[]> frames = new ArrayList<>();
      Obj listener = new Obj("Landroid/hardware/Camera$PreviewCallback;");
      listener.data = new Dynamic.Target() {
        public boolean matches(String key) { return key.startsWith("on"); }
        public Object call(Vm guest, String key, Object[] words) {
          if (key.startsWith("onPreviewFrame")) frames.add((byte[]) Vm.ref(words[1]));
          else if (key.startsWith("onError")) errors.add((int) words[1]);
          else throw new AssertionError("stale callback " + key);
          return null;
        }
      };
      vm.call(legacy, "setErrorCallback", "(Landroid/hardware/Camera$ErrorCallback;)V", listener);
      vm.call(legacy, "setOneShotPreviewCallback", "(" + listener.type + ")V", listener);
      vm.call(legacy, "startPreview", "()V");
      long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5);
      while (frames.isEmpty() && System.nanoTime() < deadline) {
        if (!vm.framework.loopers.dispatch(vm.framework.now())) Thread.sleep(5);
      }
      check(display.painted() && frames.size() == 1, "display and one-shot callback");
      byte[] black = frames.get(0);
      check(black.length == 64 * 48 * 3 / 2 && black[0] == 16 && (black[64 * 48] & 255) == 128, "black NV21");
      check(camera.command("").contains("devices 1 streaming 1"), "legacy streaming");
      vm.call(legacy, "autoFocus", "(Landroid/hardware/Camera$AutoFocusCallback;)V", listener);
      vm.call(legacy, "cancelAutoFocus", "()V");
      camera.command("error 1 42");
      camera.command("disconnect 1");
      while (vm.framework.loopers.dispatch(vm.framework.now())) {}
      check(errors.equals(List.of(42, 100)), "legacy errors " + errors);
      check(events.get(events.size() - 1).equals("available 1") && display.valid(), "disconnect leaves app's surface");
      Obj fresh = (Obj) vm.callStatic(LEGACY, "open", "(I)" + LEGACY, 1);
      vm.call(legacy, "release", "()V");
      check(camera.command("").contains("devices 1 streaming 0"), "stale release");
      vm.call(fresh, "startPreview", "()V");
      camera.reset();
      check(camera.command("").contains("devices 0 streaming 0"), "legacy reset");
      check(events.get(events.size() - 1).equals("available 1"), "reset availability");

      // Taking over a busy camera must not invite another client to open it between owners.
      events.clear();
      Obj first = (Obj) vm.callStatic(LEGACY, "open", "(I)" + LEGACY, 1);
      vm.call(first, "setErrorCallback", "(Landroid/hardware/Camera$ErrorCallback;)V", listener);
      AtomicReference<Obj> opened = new AtomicReference<>();
      List<String> states = new ArrayList<>();
      for (int i = 0; i < 2; i++) {
        vm.call(manager, "openCamera", "(Ljava/lang/String;" + EXEC + DEV_CB + ")V", "1", directExecutor(), deviceCallback(opened, states));
        check(events.equals(List.of("unavailable 1")), "camera takeover " + events);
      }
      while (vm.framework.loopers.dispatch(vm.framework.now())) {}
      check(errors.equals(List.of(42, 100, 100)) && states.equals(List.of("disconnected")), "displaced owners " + errors + states);
      vm.call(first, "release", "()V");
      vm.call(opened.get(), "close", "()V");
      check(events.equals(List.of("unavailable 1", "available 1")), "last close " + events);
    }
  }

  private static void testFakeCameraLifecycleAndFrames() throws Exception {
    var manifest = Apk.read(Path.of("testapks/keyboard-fixture/keyboard-fixture.apk")).manifest();
    manifest.startTag("uses-permission", Map.of("android:name", "android.permission.CAMERA"));
    manifest.endTag("uses-permission");
    Vm vm = new Vm(List.of(), manifest.packageName());
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      vm.framework.manifest = manifest;
      new DeviceIdentity(List.of(), List.of(), null, new Camera.Options("fake", "1440x1080,640x480")).initialize(vm);
      Object pm = vm.framework.context.instance(Packages.PM);
      for (String f : Camera.FEATURES)
        check((int) vm.call(pm, "hasSystemFeature", "(Ljava/lang/String;)Z", f) == 1, "missing feature " + f);

      // Stand-in capture intent resolves only for IMAGE_CAPTURE.
      Obj photoIntent = vm.construct(Intents.TYPE, "(Ljava/lang/String;)V", "android.media.action.IMAGE_CAPTURE");
      check(vm.call(photoIntent, "resolveActivity", "(" + Packages.PM + ")" + Component.TYPE, pm) != null, "photo intent");
      Obj videoIntent = vm.construct(Intents.TYPE, "(Ljava/lang/String;)V", "android.media.action.VIDEO_CAPTURE");
      check(vm.call(videoIntent, "resolveActivity", "(" + Packages.PM + ")" + Component.TYPE, pm) == null, "no video intent");

      Object cm = vm.framework.context.instance(CM);
      String[] ids = (String[]) vm.call(cm, "getCameraIdList", "()[Ljava/lang/String;");
      check(Arrays.equals(new String[]{"0", "1"}, ids), "ids: " + Arrays.toString(ids));

      // Custom sizes reflected in characteristics and CamcorderProfile.
      Obj chars0 = (Obj) vm.call(cm, "getCameraCharacteristics", "(Ljava/lang/String;)" + CHARS, "0");
      Obj facingKey = CameraKeys.key(vm, CHARS, CameraKeys.name("LENS_FACING"));
      check(Integer.valueOf(1).equals(Interpreter.identity(vm.call(chars0, "get", "(" + Camera.P + "CameraCharacteristics$Key;)Ljava/lang/Object;", facingKey))), "back facing");
      Obj mapKey = CameraKeys.key(vm, CHARS, CameraKeys.name("SCALER_STREAM_CONFIGURATION_MAP"));
      Obj map = (Obj) vm.call(chars0, "get", "(" + Camera.P + "CameraCharacteristics$Key;)Ljava/lang/Object;", mapKey);
      Object[] sizes = (Object[]) vm.call(map, "getOutputSizes", "(I)[Landroid/util/Size;", 35);
      check(sizes.length == 2 && (int) vm.call(sizes[0], "getWidth", "()I") == 1440, "custom sizes");
      check((int) vm.callStatic("Landroid/media/CamcorderProfile;", "hasProfile", "(II)Z", 0, 1) == 1, "high profile");

      // Opening without permission throws SecurityException.
      Obj direct = directExecutor();
      List<String> devEvents = new CopyOnWriteArrayList<>();
      AtomicReference<Obj> opened = new AtomicReference<>();
      try {
        vm.call(cm, "openCamera", "(Ljava/lang/String;" + EXEC + DEV_CB + ")V", "0", direct, deviceCallback(opened, devEvents));
        throw new AssertionError("opened without permission");
      } catch (Vm.Thrown t) {
        check(t.value instanceof SecurityException, "expected SecurityException");
      }

      vm.framework.context.permissions.installGrants();

      // Availability callbacks and left-open reset semantics.
      List<String> avail = new CopyOnWriteArrayList<>();
      Obj availCb = availabilityCallback(avail);
      vm.call(cm, "registerAvailabilityCallback", "(" + EXEC + AVAIL_CB + ")V", direct, availCb);
      check(avail.equals(List.of("available 0", "available 1")), "initial avail: " + avail);

      vm.call(cm, "openCamera", "(Ljava/lang/String;" + EXEC + DEV_CB + ")V", "1", direct, deviceCallback(opened, devEvents));
      Obj leftOpen = opened.getAndSet(null);
      check(leftOpen != null, "opened camera 1");
      check(avail.equals(List.of("available 0", "available 1", "unavailable 1")), "open avail: " + avail);

      Camera.of(vm).reset();
      check(avail.equals(List.of("available 0", "available 1", "unavailable 1", "available 1")), "reset avail: " + avail);

      // Late close on stale device must not free a newly opened device.
      avail.clear();
      vm.call(cm, "openCamera", "(Ljava/lang/String;" + EXEC + DEV_CB + ")V", "1", direct, deviceCallback(opened, devEvents));
      Obj fresh = opened.getAndSet(null);
      vm.call(leftOpen, "close", "()V");
      check(avail.equals(List.of("unavailable 1")), "stale close kept fresh open: " + avail);

      // Control commands: error and disconnect.
      devEvents.clear();
      check(Camera.of(vm).command("error 1 4").equals("camera: error 1 4"), "error command");
      check(devEvents.contains("error:4"), "onError received: " + devEvents);
      check(Camera.of(vm).command("disconnect 1").equals("camera: disconnected 1"), "disconnect command");
      check(devEvents.contains("disconnected"), "onDisconnected received: " + devEvents);
      check(avail.equals(List.of("unavailable 1", "available 1")), "disconnect freed camera: " + avail);

      // Frame delivery into YUV + JPEG ImageReaders and SurfaceTexture, plus source switching.
      devEvents.clear();
      vm.call(cm, "openCamera", "(Ljava/lang/String;" + EXEC + DEV_CB + ")V", "0", direct, deviceCallback(opened, devEvents));
      Obj dev = opened.getAndSet(null);
      Obj yuvReader = (Obj) vm.callStatic(READER, "newInstance", "(IIII)" + READER, 320, 240, 35, 4);
      Obj jpegReader = (Obj) vm.callStatic(READER, "newInstance", "(IIII)" + READER, 320, 240, 256, 2);
      Obj yuvSurface = (Obj) vm.call(yuvReader, "getSurface", "()" + GuestSurface.SURFACE);
      Obj jpegSurface = (Obj) vm.call(jpegReader, "getSurface", "()" + GuestSurface.SURFACE);
      Obj texture = vm.construct(Textures.TYPE, "(Z)V", 0);
      vm.call(texture, "setDefaultBufferSize", "(II)V", 320, 240);
      Obj texSurface = vm.construct(GuestSurface.SURFACE, "(" + Textures.TYPE + ")V", texture);

      List<String> sessionStates = new CopyOnWriteArrayList<>();
      AtomicReference<Obj> sessionRef = new AtomicReference<>();
      Obj sessCb = new Obj(SESS_CB);
      sessCb.data = new Dynamic.Target() {
        public boolean matches(String key) { return key.startsWith("on"); }
        public Object call(Vm guest, String key, Object[] words) {
          if (key.startsWith("onConfigured(")) sessionRef.set((Obj) Vm.ref(words[1]));
          else if (key.startsWith("onActive(")) sessionStates.add("active");
          else if (key.startsWith("onReady(")) sessionStates.add("ready");
          else if (key.startsWith("onClosed(")) sessionStates.add("closed");
          return null;
        }
      };

      List<Obj> outConfigs = List.of(
          vm.construct(Camera.P + "params/OutputConfiguration;", "(" + GuestSurface.SURFACE + ")V", yuvSurface),
          vm.construct(Camera.P + "params/OutputConfiguration;", "(" + GuestSurface.SURFACE + ")V", jpegSurface),
          vm.construct(Camera.P + "params/OutputConfiguration;", "(" + GuestSurface.SURFACE + ")V", texSurface));
      Obj sessionConfig = vm.construct(Camera.P + "params/SessionConfiguration;",
          "(ILjava/util/List;" + EXEC + SESS_CB + ")V", 0, outConfigs, direct, sessCb);
      vm.call(dev, "createCaptureSession", "(" + Camera.P + "params/SessionConfiguration;)V", sessionConfig);
      Obj session = sessionRef.get();
      check(session != null, "session configured");

      // Inject a solid red PNG image via host control command and capture a frame.
      Path png = Files.createTempFile("apksim-cam-test-", ".png");
      try {
        BufferedImage red = new BufferedImage(32, 32, BufferedImage.TYPE_INT_RGB);
        Graphics2D g = red.createGraphics();
        g.setColor(Color.RED);
        g.fillRect(0, 0, 32, 32);
        g.dispose();
        ImageIO.write(red, "png", png.toFile());
        check(Camera.of(vm).command("image " + png).equals("camera: image " + png), "image command");

        Obj previewBuilder = (Obj) vm.call(dev, "createCaptureRequest", "(I)" + BUILDER, 1);
        vm.call(previewBuilder, "addTarget", "(" + GuestSurface.SURFACE + ")V", yuvSurface);
        vm.call(previewBuilder, "addTarget", "(" + GuestSurface.SURFACE + ")V", texSurface);
        Obj previewReq = (Obj) vm.call(previewBuilder, "build", "()" + REQ);

        CountDownLatch gotFrame = new CountDownLatch(2);
        List<Long> timestamps = new CopyOnWriteArrayList<>();
        Obj capCb = new Obj(CAP_CB);
        capCb.data = new Dynamic.Target() {
          public boolean matches(String key) { return key.startsWith("onCapture"); }
          public Object call(Vm guest, String key, Object[] words) {
            if (key.startsWith("onCaptureCompleted(")) {
              Obj total = (Obj) Vm.ref(words[3]);
              Obj tsKey = CameraKeys.key(guest, RES, CameraKeys.name("SENSOR_TIMESTAMP"));
              Object ts = Interpreter.identity(guest.call(total, "get", "(" + Camera.P + "CaptureResult$Key;)Ljava/lang/Object;", tsKey));
              if (ts instanceof Long l) timestamps.add(l);
              gotFrame.countDown();
            }
            return null;
          }
        };
        vm.call(session, "setSingleRepeatingRequest", "(" + REQ + EXEC + CAP_CB + ")I", previewReq, direct, capCb);
        check(gotFrame.await(5, TimeUnit.SECONDS), "repeating frames delivered");

        Obj yuvImg = (Obj) vm.call(yuvReader, "acquireLatestImage", "()" + IMAGE);
        check(yuvImg != null, "acquired YUV image");
        long imgTs = (long) vm.call(yuvImg, "getTimestamp", "()J");
        check(timestamps.contains(imgTs), "YUV timestamp matched TotalCaptureResult");
        Object[] planes = (Object[]) vm.call(yuvImg, "getPlanes", "()[Landroid/media/Image$Plane;");
        check(planes.length == 3, "3 YUV planes");
        ByteBuffer vBuf = (ByteBuffer) vm.bridge.toHost(vm.call(planes[2], "getBuffer", "()Ljava/nio/ByteBuffer;"), ByteBuffer.class);
        int vSample = vBuf.get(0) & 0xff;
        // Solid red in limited BT.601 has V around 240 (well above neutral 128).
        check(vSample > 200, "red image V chroma expected > 200, got " + vSample);
        vm.call(yuvImg, "close", "()V");

        // Detached SurfaceTexture latches the camera frame without GL context.
        vm.call(texture, "updateTexImage", "()V");
        check((long) vm.call(texture, "getTimestamp", "()J") > 0, "SurfaceTexture timestamp");

        // Switch to `camera off` and verify black frames (Y ~ 16).
        check(Camera.of(vm).command("off").equals("camera: off (black frames)"), "off command");
        check(Camera.of(vm).command("").contains("source off"), "report shows off");
        Thread.sleep(150);
        Obj offImg = (Obj) vm.call(yuvReader, "acquireLatestImage", "()" + IMAGE);
        check(offImg != null, "acquired off image");
        Object[] offPlanes = (Object[]) vm.call(offImg, "getPlanes", "()[Landroid/media/Image$Plane;");
        ByteBuffer yOff = (ByteBuffer) vm.bridge.toHost(vm.call(offPlanes[0], "getBuffer", "()Ljava/nio/ByteBuffer;"), ByteBuffer.class);
        check((yOff.get(0) & 0xff) <= 20, "black luma when off");
        vm.call(offImg, "close", "()V");

        // The running session draws on into a Surface that the app released.
        var preview = new java.lang.ref.WeakReference<>((GuestSurface) texSurface.data);
        vm.call(texSurface, "release", "()V");
        Thread.sleep(150); // the frame in flight
        vm.call(texture, "updateTexImage", "()V");
        long shown = (long) vm.call(texture, "getTimestamp", "()J");
        Thread.sleep(300);
        vm.call(texture, "updateTexImage", "()V");
        check((long) vm.call(texture, "getTimestamp", "()J") > shown, "no frame after the app released the Surface");

        // So it does into one that the app returned through a Parcel.
        returned(vm, yuvSurface);
        for (Obj late; (late = (Obj) vm.call(yuvReader, "acquireNextImage", "()" + IMAGE)) != null;) vm.call(late, "close", "()V");
        Thread.sleep(300);
        Obj after = (Obj) vm.call(yuvReader, "acquireLatestImage", "()" + IMAGE);
        check(after != null, "no frame after the app's Surface let go");
        vm.call(after, "close", "()V");
        returned(vm, jpegSurface); // and a request made later can still name one

        // Switch back to pattern and issue a single JPEG capture with EXIF orientation 90.
        check(Camera.of(vm).command("pattern").equals("camera: test pattern"), "pattern command");
        Obj stillBuilder = (Obj) vm.call(dev, "createCaptureRequest", "(I)" + BUILDER, 2);
        vm.call(stillBuilder, "addTarget", "(" + GuestSurface.SURFACE + ")V", jpegSurface);
        vm.call(stillBuilder, "set", "(" + Camera.P + "CaptureRequest$Key;Ljava/lang/Object;)V",
            CameraKeys.key(vm, REQ, CameraKeys.name("JPEG_ORIENTATION")), Interpreter.boxed(90));
        CountDownLatch gotJpeg = new CountDownLatch(1);
        Obj jpegCb = new Obj(CAP_CB);
        jpegCb.data = new Dynamic.Target() {
          public boolean matches(String key) { return key.startsWith("onCapture"); }
          public Object call(Vm guest, String key, Object[] words) {
            if (key.startsWith("onCaptureSequenceCompleted(")) gotJpeg.countDown();
            return null;
          }
        };
        vm.call(session, "captureSingleRequest", "(" + REQ + EXEC + CAP_CB + ")I",
            vm.call(stillBuilder, "build", "()" + REQ), direct, jpegCb);
        check(gotJpeg.await(5, TimeUnit.SECONDS), "JPEG capture completed");
        Obj jpegImg = (Obj) vm.call(jpegReader, "acquireNextImage", "()" + IMAGE);
        check(jpegImg != null, "acquired JPEG image");
        Object[] jpegPlanes = (Object[]) vm.call(jpegImg, "getPlanes", "()[Landroid/media/Image$Plane;");
        ByteBuffer jb = (ByteBuffer) vm.bridge.toHost(vm.call(jpegPlanes[0], "getBuffer", "()Ljava/nio/ByteBuffer;"), ByteBuffer.class);
        byte[] jpegBytes = new byte[jb.remaining()];
        jb.get(jpegBytes);
        vm.call(jpegImg, "close", "()V");
        check((jpegBytes[0] & 0xff) == 0xff && (jpegBytes[1] & 0xff) == 0xd8, "JPEG SOI");
        Obj exif = vm.construct("Landroid/media/ExifInterface;", "(Ljava/io/InputStream;)V",
            vm.bridge.toGuest(new java.io.ByteArrayInputStream(jpegBytes), "Ljava/io/InputStream;"));
        check((int) vm.call(exif, "getAttributeInt", "(Ljava/lang/String;I)I", "Orientation", 0) == 6, "EXIF orientation 90");

        // Stop repeating -> onReady, close -> onClosed.
        vm.call(session, "stopRepeating", "()V");
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5);
        while (!sessionStates.contains("ready") && System.nanoTime() < deadline) Thread.sleep(10);
        check(sessionStates.contains("active") && sessionStates.contains("ready"), "session states: " + sessionStates);
        vm.call(session, "close", "()V");
        check(sessionStates.contains("closed"), "session closed: " + sessionStates);
        for (int i = 0; i < 100 && preview.get() != null; i++) { System.gc(); Thread.sleep(20); }
        check(preview.get() == null, "a closed session keeps its outputs");
      } finally {
        Files.deleteIfExists(png);
        vm.call(yuvReader, "close", "()V");
        vm.call(jpegReader, "close", "()V");
        vm.call(texSurface, "release", "()V");
        vm.call(texture, "release", "()V");
        vm.call(dev, "close", "()V");
        vm.call(cm, "unregisterAvailabilityCallback", "(" + AVAIL_CB + ")V", availCb);
      }
      check(Camera.of(vm).command("bogus").startsWith("error:"), "bad command rejected");
    }
  }

  /** A program's picture over `camerawatch`, without an app. scripts/camera-check.py has the rest. */
  private static void testProgramsPictures() throws Exception {
    var manifest = Apk.read(Path.of("testapks/legacy-camera-fixture/legacy-camera-fixture.apk")).manifest();
    Vm vm = new Vm(List.of(), manifest.packageName());
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads;
         var server = new java.net.ServerSocket(0, 1, java.net.InetAddress.getLoopbackAddress());
         var client = new java.net.Socket(server.getInetAddress(), server.getLocalPort());
         var socket = server.accept()) {
      client.setSoTimeout(5000);
      vm.framework.manifest = manifest;
      new DeviceIdentity(List.of(), List.of(), null, new Camera.Options("fake", "64x48")).initialize(vm);
      vm.framework.context.permissions.installGrants();
      Camera camera = Camera.of(vm);
      Thread served = new Thread(() -> {
        try {
          camera.serve(socket, new java.io.InputStreamReader(socket.getInputStream()), new java.io.PrintWriter(socket.getOutputStream(), true));
        } catch (java.io.IOException e) { throw new java.io.UncheckedIOException(e); }
      }, "apksim-test-camerawatch");
      served.start();
      var told = new java.io.BufferedReader(new java.io.InputStreamReader(client.getInputStream()));
      var say = new java.io.PrintWriter(client.getOutputStream(), true);
      check("ok camerawatch".equals(told.readLine()) && "camera idle".equals(told.readLine()), "greeting");
      Obj front = (Obj) vm.callStatic(LEGACY, "open", "(I)" + LEGACY, 1);
      check("camera open front".equals(told.readLine()), "told of the front camera");
      BufferedImage green = new BufferedImage(8, 8, BufferedImage.TYPE_INT_RGB);
      for (int i = 0; i < 64; i++) green.setRGB(i % 8, i / 8, 0x00ff00);
      var png = new java.io.ByteArrayOutputStream();
      ImageIO.write(green, "png", png);
      say.println("frame " + Base64.getEncoder().encodeToString(png.toByteArray()));
      until(() -> camera.command("").contains("camerawatch"), "the report names the program's picture");
      check((int) vm.call(camera.still(), "getPixel", "(II)I", 4, 4) == 0xff00ff00, "the picture is seen");
      camera.command("off");
      check("camera idle".equals(told.readLine()), "told that the camera is off");
      check((int) vm.call(camera.still(), "getPixel", "(II)I", 4, 4) == 0xff000000, "off is black");
      camera.command("pattern");
      check("camera open front".equals(told.readLine()), "told that it is on again");
      say.println("end");
      until(() -> !camera.command("").contains("camerawatch"), "the pattern is back after `end`");
      vm.call(front, "release", "()V");
      check("camera idle".equals(told.readLine()), "told of the release");
      camera.close();
      served.join(3000);
      check(!served.isAlive(), "the app's end ends the connection");
    }
  }

  private static void until(java.util.function.BooleanSupplier done, String what) throws InterruptedException {
    long end = System.nanoTime() + TimeUnit.SECONDS.toNanos(5);
    while (!done.getAsBoolean() && System.nanoTime() < end) Thread.sleep(5);
    check(done.getAsBoolean(), what);
  }

  /** A SurfaceView that detaches and returns gets a new producer; old LegacyCamera and Camera2 sessions cannot draw into it. */
  private static void testRecreatedSurfaceView() throws Exception {
    var manifest = Apk.read(Path.of("testapks/legacy-camera-fixture/legacy-camera-fixture.apk")).manifest();
    Vm vm = new Vm(List.of(), manifest.packageName());
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      vm.framework.manifest = manifest;
      new DeviceIdentity(List.of(), List.of(), null, new Camera.Options("fake", "64x48")).initialize(vm);
      vm.framework.context.permissions.installGrants();

      GuestSurface.Holder display = new GuestSurface.Holder(vm);
      View v = new View(vm.allocate(GuestSurface.VIEW), GuestSurface.VIEW, null);
      v.attached = true;
      v.width = 32;
      v.height = 24;
      display.size(v);

      // Legacy Camera: setPreviewDisplay on the initial surface, detach and return -> old preview must not paint the new surface.
      Obj legacy = (Obj) vm.callStatic(LEGACY, "open", "(I)" + LEGACY, 0);
      vm.call(legacy, "setPreviewDisplay", "(" + GuestSurface.HOLDER + ")V", display.holder);
      vm.call(legacy, "startPreview", "()V");
      GuestSurface first = display.active();
      until(first::painted, "legacy camera drew initial SurfaceView frame");
      display.detach();
      display.size(v);
      GuestSurface second = display.active();
      check(second != null && second != first, "expected new GuestSurface after detach/return");
      Thread.sleep(100);
      check(!second.painted(), "old legacy camera painted into recreated SurfaceView");
      vm.call(legacy, "release", "()V");

      // Camera2: session attached to old SurfaceView surface (and one attached while detached) must not paint the new surface.
      Object cm = vm.framework.context.instance(CM);
      Obj direct = directExecutor();
      List<String> devEvents = new CopyOnWriteArrayList<>();
      AtomicReference<Obj> opened = new AtomicReference<>();
      vm.call(cm, "openCamera", "(Ljava/lang/String;" + EXEC + DEV_CB + ")V", "0", direct, deviceCallback(opened, devEvents));
      Obj dev = opened.getAndSet(null);
      check(dev != null, "camera2 open");
      try {
        AtomicReference<Obj> created = new AtomicReference<>();
        Obj sessCb = new Obj(SESS_CB);
        sessCb.data = new Dynamic.Target() {
          public boolean matches(String key) { return key.startsWith("on"); }
          public Object call(Vm guest, String key, Object[] words) {
            if (key.startsWith("onConfigured(")) created.set((Obj) Vm.ref(words[1]));
            return null;
          }
        };
        Obj oc = vm.construct(Camera.P + "params/OutputConfiguration;", "(" + GuestSurface.SURFACE + ")V", display.surface);
        Obj sc = vm.construct(Camera.P + "params/SessionConfiguration;", "(ILjava/util/List;" + EXEC + SESS_CB + ")V",
            0, List.of(oc), direct, sessCb);
        vm.call(dev, "createCaptureSession", "(" + Camera.P + "params/SessionConfiguration;)V", sc);
        Obj session = created.get();
        check(session != null, "camera2 session configured");
        Obj builder = (Obj) vm.call(dev, "createCaptureRequest", "(I)" + BUILDER, 1);
        vm.call(builder, "addTarget", "(" + GuestSurface.SURFACE + ")V", display.surface);
        vm.call(session, "setSingleRepeatingRequest", "(" + REQ + EXEC + CAP_CB + ")I",
            vm.call(builder, "build", "()" + REQ), direct, null);
        until(second::painted, "camera2 drew initial SurfaceView frame");
        display.detach();
        display.size(v);
        GuestSurface third = display.active();
        check(third != null && third != second, "expected third GuestSurface after detach/return");
        Thread.sleep(100);
        check(!third.painted(), "old camera2 session painted into recreated SurfaceView");
        vm.call(session, "close", "()V");

        // A session created while the SurfaceView is detached must not latch onto the next surface when it returns.
        display.detach();
        AtomicReference<Obj> lateCreated = new AtomicReference<>();
        Obj lateCb = new Obj(SESS_CB);
        lateCb.data = new Dynamic.Target() {
          public boolean matches(String key) { return key.startsWith("on"); }
          public Object call(Vm guest, String key, Object[] words) {
            if (key.startsWith("onConfigured(")) lateCreated.set((Obj) Vm.ref(words[1]));
            return null;
          }
        };
        Obj lateOc = vm.construct(Camera.P + "params/OutputConfiguration;", "(" + GuestSurface.SURFACE + ")V", display.surface);
        Obj lateSc = vm.construct(Camera.P + "params/SessionConfiguration;", "(ILjava/util/List;" + EXEC + SESS_CB + ")V",
            0, List.of(lateOc), direct, lateCb);
        vm.call(dev, "createCaptureSession", "(" + Camera.P + "params/SessionConfiguration;)V", lateSc);
        Obj lateSession = lateCreated.get();
        check(lateSession != null, "late camera2 session configured");
        display.size(v);
        GuestSurface fourth = display.active();
        check(fourth != null && fourth != third, "expected fourth GuestSurface");
        Obj lateBuilder = (Obj) vm.call(dev, "createCaptureRequest", "(I)" + BUILDER, 1);
        vm.call(lateBuilder, "addTarget", "(" + GuestSurface.SURFACE + ")V", display.surface);
        vm.call(lateSession, "setSingleRepeatingRequest", "(" + REQ + EXEC + CAP_CB + ")I",
            vm.call(lateBuilder, "build", "()" + REQ), direct, null);
        Thread.sleep(100);
        check(!fourth.painted(), "detached-at-creation camera2 session latched onto recreated SurfaceView");
        vm.call(lateSession, "close", "()V");
      } finally {
        vm.call(dev, "close", "()V");
      }
    }
  }

  public static void main(String[] args) throws Exception {
    testOptionsValidation();
    testOffMode();
    testLegacyControls();
    testFakeCameraLifecycleAndFrames();
    testProgramsPictures();
    testRecreatedSurfaceView();
    System.out.println("camera checks passed");
  }
}
