package dev.apksim;

import android.app.Activity;
import android.app.ActivityThread;
import android.app.Application;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.ActivityInfo;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.drawable.Drawable;
import android.os.Binder;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Parcel;
import android.service.wallpaper.IWallpaperConnection;
import android.service.wallpaper.IWallpaperService;
import android.service.wallpaper.WallpaperService;
import android.view.Display;
import android.view.MotionEvent;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.WindowManager;
import com.android.internal.view.BaseSurfaceHolder;
import com.google.android.wearable.compat.WearableActivityController;
import java.io.IOException;
import java.io.InputStream;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Proxy;
import java.nio.file.Files;
import java.nio.file.NoSuchFileException;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.security.DigestInputStream;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.function.Consumer;
import org.robolectric.Shadows;
import org.robolectric.shadows.ShadowPackageManager;
import org.robolectric.util.ReflectionHelpers;

/**
 * Wear OS watch faces: the `watchface` control command. A watch face is a wallpaper: the system binds the app's service, gives
 * its engine a surface and tells it when the watch is ambient, where it is tapped and what its complications show. Here the
 * surface is a SurfaceView's, in an activity of this class on the app's stack or, with {@code --launcher}, on the watch's own
 * screens ({@link WearHome}): input, screenshots and `settle` treat it as they do any screen. The rest goes through androidx's control service, to which the tile host's APK has the client
 * ({@code dev.apksim.tilehost.FaceClient}), so an app shrunk by R8 works. Nothing here is loaded before the command is used.
 * docs/internals/wear-watch-faces.md.
 */
final class WearWatchFaces {
  private static final String ACTION = WallpaperService.SERVICE_INTERFACE;
  private static final String CATEGORY = "com.google.android.wearable.watchface.category.WATCH_FACE";
  /** A runtime for the Watch Face Format has services of this category, which take the package of the face to draw. */
  private static final String RUNTIME_CATEGORY = "com.google.android.wearable.watchface.category.RUNTIME_WATCH_FACE_SERVICE";
  private static final String FORMAT_VERSION = "com.google.wear.watchface.format.version";
  /** The service to bind, and for a face in the Watch Face Format its APK. */
  private static final String FACE = "dev.apksim.watchFace", FORMAT = "dev.apksim.watchFaceFormat", NAME = "dev.apksim.watchFaceName";
  private static final int TAP_DOWN = 0, TAP_CANCEL = 1, TAP_UP = 2;  // IInteractiveWatchFace's

  private static final int EMPTY = 2;  // ComplicationData.TYPE_EMPTY: a slot that is to start without anything

  /** How long a face has to report itself to its control service's client: as long as a complication has to answer. */
  private static final long LOADING_MS = 20_000;

  /** A face to show: the service to bind, for one in the Watch Face Format its file among {@link #copies} (else null), and its name in the answers. */
  record Face(ComponentName service, String apk, String name) {
    Bundle extras() {
      Bundle b = new Bundle();
      b.putParcelable(FACE, service);
      b.putString(FORMAT, apk);
      b.putString(NAME, name);
      return b;
    }

    static Face of(Bundle b) {
      ComponentName service = b.getParcelable(FACE, ComponentName.class);
      String apk = b.getString(FORMAT);
      // A recording made before the name was kept has none.
      return new Face(service, apk, b.getString(NAME, apk != null ? apk : service.flattenToShortString()));
    }

    static Face of(ComponentName service) {
      return new Face(service, null, service.flattenToShortString());
    }
  }

  private static int nextInstance = 1;
  /** The watch face shown, or null. */
  private static Shown current;
  /** What the user chose for each face, which a watch remembers too: until `remove`. */
  private static final Map<String, Chosen> CHOSEN = new HashMap<>();
  /**
   * The complication's id for each face and slot, "FACE SLOT", whatever is in the slot. A source is told it, and knows the slot by it when the face is
   * made again. The same face in an activity, over the lock screen, has its own beside the watch's: both may be there at once.
   */
  private static final Map<String, Integer> INSTANCES = new HashMap<>();

  /** Settings with their options, and slots with their sources: a null source is a slot that was emptied. */
  private record Chosen(Map<String, String> style, Map<String, Source> slots) {}

  private record Source(String name, String type) {}

  private WearWatchFaces() {}

  static String command(Application app, Consumer<Face> start, String[] a) {
    String sub = a.length > 1 ? a[1] : "status";
    resolve();
    switch (sub) {
      case "list" -> {
        List<ServiceInfo> faces = faces(app);
        if (faces.isEmpty()) return "watch faces: none (no service with the category " + CATEGORY + ")";
        StringBuilder b = new StringBuilder("watch faces:");
        for (ServiceInfo s : faces) {
          b.append(b.charAt(b.length() - 1) == ':' ? " " : "; ").append(name(s).flattenToShortString())
              .append(" \"").append(s.loadLabel(app.getPackageManager())).append('"');
        }
        return b.toString();
      }
      case "show" -> {
        if (a.length < 3) return usage();
        String asked = String.join(" ", Arrays.copyOfRange(a, 2, a.length));  // a file's path may have spaces
        ComponentName face;
        String format = null, name;
        try {
          if (asked.endsWith(".apk")) {
            face = runtime(app);
            Path installed = copy(app, Storage.absolute(asked));
            format = installed.getFileName().toString();
            try {
              name = install(app, installed);
            } catch (IllegalArgumentException e) {
              installed.toFile().delete();
              throw e;
            }
            dropOlder(name, installed);
          } else {
            face = find(app, asked);
            name = face.flattenToShortString();
          }
        } catch (IllegalArgumentException e) {
          return Answers.failed("error: " + e.getMessage());
        }
        if (!Files.isRegularFile(WearTiles.hostApk())) {
          return Answers.failed("error: no tile host at " + WearTiles.hostApk()
              + ": watch faces need a source checkout of apksim, where scripts/build-tile-host.sh builds it");
        }
        Face shown = new Face(face, format, name);
        if (format != null) WearHome.installed(shown);
        start.accept(shown);
        return "ok " + name;
      }
      case "status" -> {
        Face picked = WearHome.picked();
        return current != null ? current.status() : picked == null ? "no watch face" : picked.name() + " not loaded (launcher face)";
      }
      case "set", "style", "remove" -> {
        if (current == null && sub.equals("remove") && WearHome.picked() != null) {
          CHOSEN.remove(WearHome.picked().name());
          WearHome.takeAway();
          return "ok";
        }
        if (current == null) return Answers.failed("error: no watch face is shown (watchface show COMPONENT)");
        return switch (sub) {
          case "set" -> a.length < 3 || a.length > 5 ? usage() : current.choose(a[2], a.length > 3 ? a[3] : null, a.length > 4 ? a[4] : null);
          case "style" -> a.length > 3 ? usage() : current.style(a.length > 2 ? a[2] : null);
          default -> {
            Shown gone = current;
            // One in an activity, over the lock screen, may be of the watch's own face, which stays with what was chosen for it.
            Face own = gone == WearHome.live() ? null : WearHome.picked();
            if (own == null || !own.name().equals(gone.name)) CHOSEN.remove(gone.name);
            current = null;  // now, not as it is destroyed: a command until then has no choices to change
            gone.taken.run();
            yield "ok";
          }
        };
      }
      default -> {
        return usage();
      }
    }
  }

  /**
   * On the watch's own screens the picked face is meant, also when an activity's behind them was made again since. Elsewhere
   * it is when the one that was shown there has gone.
   */
  private static void resolve() {
    if (current == null || WearHome.front() && WearHome.picked() != null) current = WearHome.live();
  }

  private static String usage() {
    return Answers.failed("usage: watchface [status | list | show COMPONENT|FACE.apk | set SLOT [SOURCE [TYPE]] | style [SETTING=OPTION] | remove]");
  }

  /** The name of the watch face that is shown and loaded, as `watchface` has it, or null. */
  static String loaded() {
    resolve();
    return current != null && current.ready && !current.failed() ? current.name : null;
  }

  /** The slots of the watch face shown that have SOURCE, one of the app's, or would have it once the style switches them on. */
  static List<Integer> slotsOf(ComponentName source) {
    resolve();
    List<Integer> out = new ArrayList<>();
    if (loaded() == null || !(current.client("slots") instanceof int[] slots)) return out;  // a face without its control service has none
    for (int slot : slots) {
      WearComplications.Filled shown = current.slots.get(slot);
      Source given = current.off(slot) ? current.given(slot, current.chosen()) : null;
      if (shown != null ? shown.status().startsWith(source.flattenToShortString() + " ")
          : given != null && !WearSystemComplications.has(given.name()) && WearComplications.named(current.app, given.name()).equals(source)) out.add(slot);
    }
    return out;
  }

  static List<ServiceInfo> faces(Application app) {
    return services(app, CATEGORY, app.getPackageName());
  }

  /** Of the package PKG, or of any for null. */
  private static List<ServiceInfo> services(Application app, String category, String pkg) {
    List<ServiceInfo> out = new ArrayList<>();
    for (ResolveInfo r : app.getPackageManager().queryIntentServices(
        new Intent(ACTION).addCategory(category).setPackage(pkg), PackageManager.GET_META_DATA)) {
      out.add(r.serviceInfo);
    }
    return out;
  }

  static ComponentName name(ServiceInfo s) {
    return new ComponentName(s.packageName, s.name);
  }

  /** The picture that a face's manifest has for a watch's list of faces, or null. */
  static Drawable preview(Application app, ServiceInfo face) {
    if (face.metaData == null) return null;
    int id = 0;
    if (app.getResources().getConfiguration().isScreenRound()) id = face.metaData.getInt("com.google.android.wearable.watchface.preview_circular");
    if (id == 0) id = face.metaData.getInt("com.google.android.wearable.watchface.preview");
    try {
      return id == 0 ? null : app.getDrawable(id);
    } catch (RuntimeException e) {
      return null;  // one the framework cannot load here: the name is enough
    }
  }

  /** COMPONENT as `tile show` takes one: PKG/.Face, .Face, a full class name, or a simple name only one face has. */
  private static ComponentName find(Application app, String asked) {
    String pkg = app.getPackageName();
    String wanted = asked.startsWith(pkg + "/") ? asked.substring(pkg.length() + 1) : asked;
    if (wanted.startsWith(".")) wanted = pkg + wanted;
    List<ComponentName> simple = new ArrayList<>();
    List<String> all = new ArrayList<>();
    for (ServiceInfo s : faces(app)) {
      if (s.name.equals(wanted)) return name(s);
      if (s.name.endsWith("." + wanted)) simple.add(name(s));
      all.add(name(s).flattenToShortString());
    }
    if (simple.size() == 1) return simple.get(0);
    throw new IllegalArgumentException(simple.size() > 1 ? asked + " could be any of " + simple
        : "no watch face " + asked + (all.isEmpty() ? " (the app has none)" : "; the app has " + String.join(", ", all)));
  }

  /**
   * The service that draws a face in the Watch Face Format: the app's, which is then a runtime for that format, else one of another
   * package, as on a watch. A plugin adds such a package.
   */
  private static ComponentName runtime(Application app) {
    List<ServiceInfo> all = services(app, RUNTIME_CATEGORY, app.getPackageName());
    if (all.isEmpty()) all = services(app, RUNTIME_CATEGORY, null);
    if (all.isEmpty()) {
      throw new IllegalArgumentException("a face in the Watch Face Format is drawn by a runtime for it, and there is none:"
          + " neither the app nor a plugin's package has a service of the category " + RUNTIME_CATEGORY);
    }
    return name(all.get(0));
  }

  /** Where the copies are: in the data slot, so a recording's checkpoint has them, and its replay finds them in a slot of its own. */
  private static Path copies() {
    return SlotDevice.currentDir().resolve("watch-faces");
  }

  /**
   * The face's APK as a device installs it, by a copy, which has the face's package and the hash of the contents in its name:
   * one that was built again is another file, whatever its size and time are, and so has its own resources.
   */
  private static Path copy(Application app, Path apk) {
    Path part = null;
    try {
      Path dir = Files.createDirectories(copies());
      // A name of its own each time, as the resources of an APK that was read are kept by its path. No package's starts with a hyphen.
      try (var left = Files.newDirectoryStream(dir, "-new*")) {
        for (Path p : left) Files.delete(p);  // of a process that was killed here
      }
      part = Files.createTempFile(dir, "-new", ".apk");
      MessageDigest sha = MessageDigest.getInstance("SHA-256");
      try (InputStream in = new DigestInputStream(Files.newInputStream(apk), sha)) {
        Files.copy(in, part, StandardCopyOption.REPLACE_EXISTING);
      }
      PackageInfo info = null;
      try {
        info = app.getPackageManager().getPackageArchiveInfo(part.toString(), 0);
      } catch (RuntimeException e) {
        System.err.println("[apksim] " + apk + ": " + e);
      }
      if (info == null) throw new IllegalArgumentException("not an APK that can be read: " + apk);
      Path to = dir.resolve(info.packageName + "-" + HexFormat.of().formatHex(sha.digest()) + ".apk");
      if (!Files.exists(to)) Files.move(part, to, StandardCopyOption.ATOMIC_MOVE);
      return to;
    } catch (NoSuchFileException e) {
      throw new IllegalArgumentException("no file " + apk);
    } catch (IOException | NoSuchAlgorithmException e) {
      throw new IllegalArgumentException(apk + ": " + e);
    } finally {
      if (part != null) part.toFile().delete();
    }
  }

  /** Deletes the copies of other builds of PKG, whose APK is now INSTALLED. A package's name has no hyphen, so no other package's. */
  private static void dropOlder(String pkg, Path installed) {
    try (var all = Files.newDirectoryStream(installed.getParent(), pkg + "-*")) {
      for (Path p : all) if (!p.equals(installed)) Files.delete(p);
    } catch (IOException e) {
      System.err.println("[apksim] an older copy of a watch face stays: " + e);
    }
  }

  /** The app's own package, installed already, when it is a face: one run with nothing beside it, whose runtime is a plugin's. */
  private static String itself(Application app, Path apk) {
    String name = app.getPackageName();
    try {
      app.getPackageManager().getProperty(FORMAT_VERSION, name);
      // The file it was launched from may hold another build by now, which would be compared with itself.
      if (!ApkCache.launchedIsThere()) throw new IllegalArgumentException("the APK of " + name + " has changed since it was launched: start apksim again");
      if (Files.mismatch(apk, Path.of(app.getApplicationInfo().sourceDir)) == -1) return name;
    } catch (PackageManager.NameNotFoundException e) {
      throw new IllegalArgumentException("that is the app itself, which is not in the Watch Face Format: no <property> " + FORMAT_VERSION);
    } catch (IOException e) {
      throw new IllegalArgumentException("cannot compare " + apk + " with the app: " + e);
    }
    throw new IllegalArgumentException("another build of " + name + ", which is the app that runs: start apksim with this one");
  }

  /** The copy named APK or, once {@link #dropOlder} has deleted it, that of the build of its package that was installed after it. */
  private static Path installed(String apk) {
    Path copy = copies().resolve(apk);
    if (Files.exists(copy)) return copy;
    try (var all = Files.newDirectoryStream(copies(), apk.substring(0, apk.lastIndexOf('-') + 1) + "*")) {
      for (Path p : all) return p;
    } catch (IOException e) {
      System.err.println("[apksim] no copy of the watch face: " + e);
    }
    return copy;
  }

  /** Makes the package manager know the face's APK, which has resources and no code: its package. */
  private static String install(Application app, Path apk) {
    PackageInfo info = null;
    try {
      info = app.getPackageManager().getPackageArchiveInfo(apk.toString(), PackageManager.GET_META_DATA);
    } catch (RuntimeException e) {
      System.err.println("[apksim] " + apk + ": " + e);
    }
    if (info == null) throw new IllegalArgumentException("not an APK that can be read: " + apk);
    if (info.packageName.equals(app.getPackageName())) return itself(app, apk);
    info.applicationInfo.sourceDir = info.applicationInfo.publicSourceDir = apk.toString();
    info.applicationInfo.flags |= ApplicationInfo.FLAG_INSTALLED;
    ShadowPackageManager packages = Shadows.shadowOf(app.getPackageManager());
    PackageInfo before = null;
    try {
      before = app.getPackageManager().getPackageInfo(info.packageName, 0);
      if (apk.toString().equals(before.applicationInfo.sourceDir)) return info.packageName;
      before = packages.getInternalMutablePackageInfo(info.packageName);
    } catch (PackageManager.NameNotFoundException e) {
      // It is new.
    }
    packages.installPackage(info);
    try {
      app.getPackageManager().getProperty(FORMAT_VERSION, info.packageName);
    } catch (PackageManager.NameNotFoundException e) {
      if (before == null) packages.removePackage(info.packageName);
      else packages.installPackage(before);
      throw new IllegalArgumentException(info.packageName + " is not in the Watch Face Format: no <property> " + FORMAT_VERSION);
    }
    // createPackageContext has what it made of the APK that was there before, for as long as something uses it.
    ActivityThread thread = ActivityThread.currentActivityThread();
    for (String made : new String[] {"mPackages", "mResourcePackages"}) {
      Map<String, ?> loaded = ReflectionHelpers.getField(thread, made);
      synchronized (ReflectionHelpers.<Object>getField(thread, "mResourcesManager")) {
        loaded.remove(info.packageName);
      }
    }
    return info.packageName;
  }

  static Intent intent(Application app, Face face) {
    ActivityInfo info = new ActivityInfo();
    info.applicationInfo = app.getApplicationInfo();
    info.packageName = app.getPackageName();
    info.name = FaceActivity.class.getName();
    info.theme = android.R.style.Theme_Black_NoTitleBar;
    info.launchMode = ActivityInfo.LAUNCH_SINGLE_TASK;
    info.flags = ActivityInfo.FLAG_HARDWARE_ACCELERATED;
    Shadows.shadowOf(app.getPackageManager()).addOrUpdateActivity(info);
    return new Intent().setClassName(info.packageName, info.name).putExtras(face.extras()).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
  }

  /** One watch face on the screen: in an activity of its own ({@link FaceActivity}), or on the watch's own screens. */
  static final class Shown implements SurfaceHolder.Callback {
    private final Handler main = new Handler(Looper.getMainLooper());
    private final IBinder token = new Binder();
    private final Application app;
    private final Context context;
    /** The face asked for, and of one in the Watch Face Format the build that is drawn. */
    Face face;
    private final Consumer<View> screen;
    private final Runnable taken;
    private final WearableActivityController controller;
    /** The package of a face in the Watch Face Format, or null. */
    private String format;
    /** The face's name in the answers. */
    private String name;
    private SurfaceView view;
    private Object client;
    private ServiceConnection connection;
    private IWallpaperService service;
    private WallpaperService.Engine engine;
    private boolean surface;
    private boolean surfaceGiven;
    private boolean started;
    private boolean ready;
    private String error;
    /** Why the face is a wallpaper and no more, or null. */
    private String alone;
    /** What the user, or the face's own defaults, put in each slot. */
    private final Map<Integer, WearComplications.Filled> slots = new LinkedHashMap<>();
    /** The slots that have been given a source, or none, since the style last switched them on. */
    private final Set<Integer> filled = new HashSet<>();
    /** How many settings of the style the user chose the face has yet to tell its slots after, or -1 before it was given them. */
    private int styling = -1;
    /** What the face was told that the display asks of an ambient screen. */
    private boolean burnIn, lowBit;
    /** The touch that woke the watch, which the face does not hear of. */
    private boolean waking;

    /** {@code screen} puts a view on it; {@code taken}: the user has taken the face away. */
    Shown(Application app, Context context, Face face, Consumer<View> screen, Runnable taken) {
      this.app = app;
      this.context = context;
      this.face = face;
      this.screen = screen;
      this.taken = taken;
      controller = new WearableActivityController("watchface", null, new WearableActivityController.AmbientCallback() {
        @Override
        public void onEnterAmbient(Bundle details) {
          // A face is told what the display asks for as it is made. No watch's display changes, but `ambient on burnin` does that.
          if (client != null && (burnIn != details.getBoolean(WearableActivityController.EXTRA_BURN_IN_PROTECTION)
              || lowBit != details.getBoolean(WearableActivityController.EXTRA_LOWBIT_AMBIENT))) {
            down();
            show();
          } else {
            client("ambient", true);
          }
        }

        @Override
        public void onUpdateAmbient() {
          client("tick");
        }

        @Override
        public void onExitAmbient() {
          client("ambient", false);
        }
      });
    }

    void open() {
      controller.onCreate();
      controller.setAmbientEnabled();
      show();
    }

    /** It is in front: visible, and told of ambient mode. */
    void front() {
      current = this;  // also after one was shown elsewhere, over the lock screen
      controller.onResume();
      started = true;
      if (engine != null && surface) visible(true);
    }

    void pause() {
      controller.onPause();
    }

    /** Another screen covers it. */
    void stop() {
      controller.onStop();
      started = false;
      if (engine != null && surface) visible(false);
    }

    void close() {
      controller.onDestroy();
      down();
      if (current == this) current = null;
    }

    boolean failed() {
      return error != null;
    }

    /** What the face is drawn on, or null. */
    View view() {
      return view;
    }

    private void show() {
      current = this;
      format = null;
      name = face.name();
      view = new SurfaceView(context);
      view.getHolder().setFormat(PixelFormat.RGBA_8888);
      view.getHolder().addCallback(this);
      screen.accept(view);
      if (face.apk() != null) {
        try {
          Path copy = installed(face.apk());
          name = format = install(app, copy);
          face = new Face(face.service(), copy.getFileName().toString(), name);
        } catch (IllegalArgumentException e) {
          fail(e.getMessage());
          return;
        }
      }
      // Taken down again by the next `show` while its messages are on their way.
      SurfaceView of = view;
      Runnable changed = () -> {
        if (view == of) slotsChanged();
      };
      Consumer<String> failed = why -> {
        if (view == of) fail(why);
      };
      try {
        client = WearTiles.hostClass("dev.apksim.tilehost.FaceClient")
            .getConstructor(Context.class, Runnable.class, Consumer.class).newInstance(app, changed, failed);
      } catch (ReflectiveOperationException | RuntimeException | LinkageError e) {
        brokenHost(e);
        return;
      }
      main.postDelayed(() -> {
        if (view == of && !ready && error == null) alone("its control service gave no face in " + LOADING_MS / 1000 + " s");
      }, LOADING_MS);
      Runnable attach = () -> {
        if (view == of) attach();
      };
      String flags = WearableActivityController.displayFlags();
      burnIn = flags.contains("burnin");
      lowBit = flags.contains("lowbit");
      // The engine is made after the client has asked for it, which is how androidx makes the two one face.
      Object bound = client("bind", face.service().getPackageName(), format, "apksim-" + nextInstance++, WearableActivityController.ambient(),
          burnIn, lowBit, attach);
      if (Boolean.FALSE.equals(bound)) alone("no control service");
    }

    /** The app has no control service (androidx's WatchFaceControlService), or has one that does not know this face in time: it is a wallpaper and no more. */
    private void alone(String why) {
      alone = why;
      System.err.println("[apksim] watch face " + name + ": " + why + ", so it only draws");
      client("close");
      client = null;
      attach();
      if (engine != null) ready = true;
    }

    private void brokenHost(Throwable why) {
      WearTiles.forgetHostClasses();
      fail("the tile host does not work, build it again with scripts/build-tile-host.sh: " + why);
    }

    /** Binds the wallpaper service and has it make an engine. */
    private void attach() {
      if (connection != null) return;
      connection = new ServiceConnection() {
        @Override
        public void onServiceConnected(ComponentName name, IBinder binder) {
          if (connection != this || service != null) return;
          service = IWallpaperService.Stub.asInterface(binder);
          Rect none = new Rect();
          int w = context.getResources().getDisplayMetrics().widthPixels, h = context.getResources().getDisplayMetrics().heightPixels;
          try {
            service.attach(told(this), token, WindowManager.LayoutParams.TYPE_WALLPAPER, false, w, h, none,
                Display.DEFAULT_DISPLAY, 1 /* WallpaperManager.FLAG_SYSTEM */, null, null);
          } catch (android.os.RemoteException e) {
            fail(e.toString());
          }
        }

        @Override
        public void onServiceDisconnected(ComponentName name) {}

        @Override
        public void onNullBinding(ComponentName name) {
          fail("its onBind returned null");
        }
      };
      Intent intent = new Intent(ACTION).setComponent(face.service());
      if (!app.bindService(intent, connection, Context.BIND_AUTO_CREATE)) fail("it could not be bound");
    }

    /** What the wallpaper service tells the system. A proxy: javac cannot extend the Stub, which Robolectric has instrumented. */
    private IWallpaperConnection told(ServiceConnection of) {
      Binder binder = new Binder();
      return (IWallpaperConnection) Proxy.newProxyInstance(IWallpaperConnection.class.getClassLoader(),
          new Class<?>[] {IWallpaperConnection.class}, (proxy, method, args) -> {
            switch (method.getName()) {
              // Called as the engine is about to be made, in the same message: it is there in the next one.
              case "attachEngine" -> main.post(() -> {
                if (connection != of) return;
                engine = ReflectionHelpers.getField(args[0], "mEngine");
                if (engine == null) fail("it made no engine");
                else if (surface) giveSurface();
              });
              case "asBinder" -> {
                return binder;
              }
              case "equals" -> {
                return proxy == args[0];
              }
              case "hashCode" -> {
                return System.identityHashCode(proxy);
              }
              default -> {}
            }
            return null;
          });
    }

    /**
     * The engine has no window, so no surface of its own: it is given the view's, and told of it as the system does. The
     * fields are what WallpaperService.Engine.updateSurface sets.
     */
    private void giveSurface() {
      int w = view.getWidth(), h = view.getHeight();
      BaseSurfaceHolder holder = (BaseSurfaceHolder) engine.getSurfaceHolder();
      holder.mSurface = view.getHolder().getSurface();
      holder.setSurfaceFrameSize(w, h);
      for (String size : new String[] {"mCurWidth", "mWidth"}) ReflectionHelpers.setField(WallpaperService.Engine.class, engine, size, w);
      for (String size : new String[] {"mCurHeight", "mHeight"}) ReflectionHelpers.setField(WallpaperService.Engine.class, engine, size, h);
      for (String flag : new String[] {"mCreated", "mSurfaceCreated", "mReportedSurfaceCreated", "mDrawingAllowed"}) {
        ReflectionHelpers.setField(WallpaperService.Engine.class, engine, flag, true);
      }
      // The holder's callbacks are told as well: androidx's OpenGL renderer has its surface from them.
      if (!surfaceGiven) {
        engine.onSurfaceCreated(holder);
        for (SurfaceHolder.Callback c : callbacks(holder)) c.surfaceCreated(holder);
      }
      surfaceGiven = true;
      engine.onSurfaceChanged(holder, PixelFormat.RGBA_8888, w, h);
      for (SurfaceHolder.Callback c : callbacks(holder)) c.surfaceChanged(holder, PixelFormat.RGBA_8888, w, h);
      engine.onSurfaceRedrawNeeded(holder);
      for (SurfaceHolder.Callback c : callbacks(holder)) {
        if (c instanceof SurfaceHolder.Callback2 c2) c2.surfaceRedrawNeeded(holder);
      }
      visible(started);
      if (client == null) ready = true;
    }

    private static List<SurfaceHolder.Callback> callbacks(BaseSurfaceHolder holder) {
      return holder.mCallbacks == null ? List.of() : List.copyOf(holder.mCallbacks);
    }

    /** As the system, tells the engine of a change only. */
    private void visible(boolean is) {
      if (ReflectionHelpers.<Boolean>getField(engine, "mReportedVisible") == is) return;
      for (String flag : new String[] {"mVisible", "mReportedVisible"}) ReflectionHelpers.setField(WallpaperService.Engine.class, engine, flag, is);
      engine.onVisibilityChanged(is);
    }

    @Override
    public void surfaceCreated(SurfaceHolder holder) {}

    @Override
    public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) {
      if (view == null || holder != view.getHolder()) return;
      surface = true;
      if (engine != null) giveSurface();
    }

    @Override
    public void surfaceDestroyed(SurfaceHolder holder) {
      if (view == null || holder != view.getHolder() || !surface) return;
      surface = false;
      if (engine == null) return;
      visible(false);
      ReflectionHelpers.setField(WallpaperService.Engine.class, engine, "mDrawingAllowed", false);
      ReflectionHelpers.callInstanceMethod(WallpaperService.Engine.class, engine, "reportSurfaceDestroyed");
      surfaceGiven = false;
    }

    void touch(MotionEvent event) {
      int action = event.getActionMasked();
      int type = action == MotionEvent.ACTION_DOWN ? TAP_DOWN : action == MotionEvent.ACTION_UP ? TAP_UP
          : action == MotionEvent.ACTION_CANCEL ? TAP_CANCEL : -1;
      if (type == TAP_DOWN) waking = controller.isAmbient();
      if (waking && type == TAP_DOWN) WearableActivityController.setAmbient(false);
      if (type != -1 && !waking) client("touch", (int) event.getX(), (int) event.getY(), type);
    }

    /**
     * The face is there, or its slots may have changed: a style moves them, and switches them on and off. As on a watch, only those that are on
     * have a source: one that is switched off is deactivated and asked for nothing, and is activated when the slot is on again.
     */
    private void slotsChanged() {
      Chosen chosen = chosen();
      if (styling == -1) {
        styling = 0;
        for (Map.Entry<String, String> s : chosen.style().entrySet()) if (client("choose", s.getKey(), s.getValue()) == null) styling++;
      } else if (styling > 0) {
        styling--;
      }
      if (styling > 0) return;  // called again for each, and only the last has the slots of the whole style
      ready = true;
      for (int id : (int[]) client("slots")) {
        if (error != null) return;
        if (off(id)) {
          if (!filled.remove(id)) continue;
          WearComplications.Filled old = slots.remove(id);
          if (old != null) old.end();
          give(id, null);
        } else if (filled.add(id)) {
          fill(id, chosen);
        }
      }
    }

    /** What the user chose for this face: nothing yet if `remove` took another one of it away. */
    private Chosen chosen() {
      return CHOSEN.computeIfAbsent(name, f -> new Chosen(new LinkedHashMap<>(), new HashMap<>()));
    }

    /** Whether the style has switched the slot off. */
    private boolean off(int id) {
      return client("bounds", id) == null;
    }

    /** Gives the slot what the user chose, or one of its default sources. */
    private void fill(int id, Chosen chosen) {
      Source source = given(id, chosen);
      if (source != null) set("" + id, source.name(), source.type());
    }

    /** What the user chose for the slot, or the first of its default sources that it takes. Null for none. */
    private Source given(int id, Chosen chosen) {
      String slot = "" + id;
      if (chosen.slots().containsKey(slot)) return chosen.slots().get(slot);
      List<?> sources = (List<?>) client("defaults", id);
      int[] types = (int[]) client("defaultTypes", id);
      for (int i = 0; i < sources.size(); i++) {
        ComponentName source = (ComponentName) sources.get(i);
        if (!source.getPackageName().equals(app.getPackageName())) continue;
        String type = WearComplications.typeNames(new int[] {types[i]});
        Source own = taken(id, source.getClassName(), type);
        if (own != null) return own;
      }
      int[] system = (int[]) client("systemDefault", id);  // the watch's own, by its number, and its type
      if (system == null) return null;  // a tile host of before: the face says so
      String source = WearSystemComplications.name(system[0]), type = WearComplications.typeNames(new int[] {system[1]});
      return source == null || system[1] == EMPTY ? null : taken(id, source, type);
    }

    /** SOURCE with TYPE, or with none if the slot does not take that one of it. Null if it takes nothing of it. */
    private Source taken(int id, String source, String type) {
      int[] types = (int[]) client("types", id);
      for (String t : type.isEmpty() ? new String[] {null} : new String[] {type, null}) {
        try {
          WearComplications.typeForSlot(app, source, t, types);
          return new Source(source, t);
        } catch (IllegalArgumentException e) {
          // The next one.
        }
      }
      return null;
    }

    /** What the user has `watchface set` do. */
    String choose(String slot, String source, String type) {
      String answer = set(slot, source, type);
      if (answer.equals("ok")) chosen().slots().put(slot, source == null ? null : new Source(source, type));
      return answer;
    }

    private String set(String slot, String source, String type) {
      if (!ready || client == null) return missing("slots");
      int id = -1;
      for (int s : (int[]) client("slots")) if (slot.equals("" + s)) id = s;
      if (id == -1) return Answers.failed("error: the watch face has no slot " + slot);
      int[] types = (int[]) client("types", id);
      try {
        if (source != null) WearComplications.typeForSlot(app, source, type, types);
      } catch (IllegalArgumentException e) {
        return Answers.failed("error: " + e.getMessage());
      }
      if (off(id)) return "ok";  // kept by `choose` for when the slot is on
      // The old source ends first, as both have the slot's id.
      WearComplications.Filled old = slots.remove(id);
      if (old != null) old.end();
      if (source != null) {
        WearComplications.Filled[] self = new WearComplications.Filled[1];
        int to = id;
        self[0] = WearComplications.forSlot(app, source, type, types,
            INSTANCES.computeIfAbsent((context instanceof FaceActivity ? "activity " : "") + name + " " + id, s -> WearComplications.newId()), () -> give(to, self[0]));
        slots.put(id, self[0]);
      }
      give(id, null);
      return "ok";
    }

    private void give(int slot, WearComplications.Filled source) {
      Parcel p = source == null ? null : source.parcel();
      client("data", slot, p);
      if (p == null) return;
      p.recycle();
      // An ambient face draws what it was given at the next minute: one made while ambient would be without its complications till then.
      if (controller.isAmbient()) client("tick");
    }

    private String missing(String what) {
      return Answers.failed(error != null ? "error: " + error : client != null ? "error: the watch face is loading"
          : "error: the watch face has no " + what + ": " + alone);
    }

    String style(String choice) {
      if (!ready || client == null) return missing("style");
      if (choice == null) {
        String all = (String) client("style");
        return all.isEmpty() ? "no style" : all;
      }
      int equals = choice.indexOf('=');
      if (equals < 1) return usage();
      String setting = choice.substring(0, equals), option = choice.substring(equals + 1);
      Object wrong = client("choose", setting, option);
      if (wrong == null) chosen().style().put(setting, option);
      return wrong == null ? "ok" : Answers.failed("error: " + wrong);
    }

    String status() {
      StringBuilder b = new StringBuilder(name).append(' ');
      if (error != null) return b.append("error: ").append(error).toString();
      if (!ready) return b.append("loading").toString();
      b.append("shown");
      if (client == null) return b.append(" (").append(alone).append(")").toString();
      for (int slot : (int[]) client("slots")) {
        Rect r = (Rect) client("bounds", slot);
        b.append("; slot ").append(slot).append(r == null ? " off" : " " + r.toShortString()).append(' ')
            .append(WearComplications.typeNames((int[]) client("types", slot)));
        WearComplications.Filled a = slots.get(slot);
        if (a != null) b.append(": ").append(a.status());
      }
      return b.toString();
    }

    private void fail(String why) {
      error = why.replaceAll("\\R", " ");
      System.err.println("[apksim] watch face " + name + ": " + error);
    }

    private void down() {
      for (WearComplications.Filled a : new ArrayList<>(slots.values())) a.end();
      slots.clear();
      client("close");
      client = null;
      // The engine goes with its service, which tells it that its surface is gone.
      if (service != null) {
        try {
          service.detach(token);
        } catch (android.os.RemoteException e) {
          // It is in this process.
        }
      }
      if (connection != null) app.unbindService(connection);
      service = null;
      connection = null;
      engine = null;
      view = null;
      surface = surfaceGiven = ready = false;
      styling = -1;
      filled.clear();
      error = null;
    }

    /** Calls the FaceClient's one method of that name, if there is a client: null after it failed. */
    private Object client(String method, Object... args) {
      if (client == null) return null;
      try {
        for (java.lang.reflect.Method m : client.getClass().getMethods()) {
          if (m.getName().equals(method) && m.getParameterCount() == args.length) return m.invoke(client, args);
        }
        throw new NoSuchMethodException(method);
      } catch (InvocationTargetException e) {
        e.getCause().printStackTrace();
        fail(e.getCause().toString());
      } catch (ReflectiveOperationException e) {
        brokenHost(e);
      }
      return null;
    }
  }

  /** The screen a watch face is on without {@code --launcher}. Made by Host's stack from {@link #intent}. */
  public static final class FaceActivity extends Activity {
    private Shown shown;

    @Override
    protected void onCreate(Bundle state) {
      super.onCreate(state);
      // Made again, it has the intent it was first made with, and may have shown another face since.
      open(Face.of(state != null ? state : getIntent().getExtras()));
    }

    private void open(Face face) {
      shown = new Shown(getApplication(), this, face, this::setContentView, this::finish);
      shown.open();
    }

    @Override
    protected void onSaveInstanceState(Bundle state) {
      super.onSaveInstanceState(state);
      state.putAll(shown.face.extras());
    }

    @Override
    protected void onNewIntent(Intent intent) {
      super.onNewIntent(intent);
      setIntent(intent);
      // Shown again, it comes back as it was, with what the user chose.
      Face face = Face.of(intent.getExtras());
      if (!shown.failed() && shown.face.equals(face)) return;
      shown.close();
      open(face);
    }

    @Override
    protected void onResume() {
      super.onResume();
      shown.front();
    }

    @Override
    protected void onPause() {
      shown.pause();
      super.onPause();
    }

    @Override
    protected void onStop() {
      shown.stop();
      super.onStop();
    }

    @Override
    protected void onDestroy() {
      shown.close();
      super.onDestroy();
    }

    @Override
    public boolean onTouchEvent(MotionEvent event) {
      shown.touch(event);
      return true;
    }
  }
}
