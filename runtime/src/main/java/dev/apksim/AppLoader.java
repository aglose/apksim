package dev.apksim;

import dalvik.system.PathClassLoader;
import java.io.IOException;
import java.io.InputStream;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.net.URL;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;

/**
 * The app's class loader as Android code knows it: what {@code Context.getClassLoader()} answers, a
 * {@link PathClassLoader} over the app's APKs. The app's classes themselves are the JVM's application loader's (they are
 * served to its class path, {@link AppClasses}), which is this one's parent, so asking either gives the same class.
 *
 * <p>It is there for code that puts files on the app's own path by reflection: Play Core's SplitCompat, hot-fix
 * libraries, the old MultiDex library. They find {@code pathList} in the Context's loader and set its
 * {@code dexElements} to a longer array. {@link AppClasses} asks {@link #added} for such files whenever the JVM looks
 * for a class of the app's, so one is found through this loader, through {@code Class.forName} and by the app's code
 * that names it, and is defined beside the app's own; a file put ahead of the app's replaces its classes, if the app has
 * not loaded them yet. Likewise {@link #addedLibrary} for native library folders.
 */
public final class AppLoader {
  private static final ClassLoader SYSTEM = ClassLoader.getSystemClassLoader();

  /** The app's, once its Context has been asked for it (in a test run: the running test's). */
  private static volatile AppLoader current;
  /** The thread making one: the files it opens meanwhile are the app's own APKs (DexLoading), which nothing reads. */
  private static volatile Thread making;

  /** Every one made: a test run makes one for each test, and a test may leave its own somewhere static. */
  private static final java.util.Set<ClassLoader> ALL = java.util.Collections.newSetFromMap(new java.util.WeakHashMap<>());

  private final ClassLoader loader;
  private final Object pathList;
  /** The path's elements as they were made: the app's own. */
  private final Object[] own;
  private final Object ownLibraries;
  /** The elements {@link #added} last answered for. */
  private Object[] seen;
  private volatile Added added;

  /** Files an app put on its own path: those ahead of its APKs, and those after them. */
  record Added(List<DexLoading.Opened> first, List<DexLoading.Opened> last, List<Object> elements) {
    /** The class ("a/b/C") from a file ahead of the app's, translated, or null. */
    byte[] first(String name) {
      return translate(first, name);
    }

    byte[] last(String name) {
      return translate(last, name);
    }

    private static byte[] translate(List<DexLoading.Opened> files, String name) {
      for (DexLoading.Opened file : files) {
        AppClasses classes = file.classes(SYSTEM);
        byte[] b = classes == null ? null : classes.translate(name);
        if (b != null) return b;
      }
      return null;
    }

    /** A Java resource of these files (a feature split's). */
    InputStream resource(String name) throws IOException {
      for (Object e : elements) {
        try {
          URL url = (URL) Fields.FIND_RESOURCE.invoke(e, name);
          if (url != null) return url.openStream();
        } catch (ReflectiveOperationException x) {
          // as if it had none
        }
      }
      return null;
    }
  }

  private static final class Fields {
    static final Field PATH_LIST = field("dalvik.system.BaseDexClassLoader", "pathList");
    static final Field ELEMENTS = field("dalvik.system.DexPathList", "dexElements");
    static final Field LIBRARIES = field("dalvik.system.DexPathList", "nativeLibraryPathElements");
    static final Field DEX_FILE = field("dalvik.system.DexPathList$Element", "dexFile");
    static final Field INITIALIZED = field("dalvik.system.DexPathList$Element", "initialized");
    static final Field COOKIE = field("dalvik.system.DexFile", "mCookie");
    static final Method FIND_RESOURCE;

    static {
      try {
        FIND_RESOURCE = Class.forName("dalvik.system.DexPathList$Element", false, SYSTEM).getMethod("findResource", String.class);
        FIND_RESOURCE.setAccessible(true);
      } catch (ReflectiveOperationException e) {
        throw new ExceptionInInitializerError(e);
      }
    }

    private static Field field(String cls, String name) {
      try {
        Field f = Class.forName(cls, false, SYSTEM).getDeclaredField(name);
        f.setAccessible(true);
        return f;
      } catch (ReflectiveOperationException e) {
        throw new ExceptionInInitializerError(e);
      }
    }
  }

  private AppLoader(android.content.pm.ApplicationInfo app) throws IllegalAccessException {
    ElfLoader.installSystemLibraryPath();
    String path = app.sourceDir;
    if (app.splitSourceDirs != null) path += java.io.File.pathSeparator + String.join(java.io.File.pathSeparator, app.splitSourceDirs);
    synchronized (AppLoader.class) {  // one at a time, as `making` names one thread
      making = Thread.currentThread();
      try {
        loader = new PathClassLoader(path, app.nativeLibraryDir, SYSTEM);
      } finally {
        making = null;
      }
    }
    synchronized (ALL) {
      ALL.add(loader);
    }
    pathList = Fields.PATH_LIST.get(loader);
    own = ((Object[]) Fields.ELEMENTS.get(pathList)).clone();
    ownLibraries = Fields.LIBRARIES.get(pathList);
    seen = own;
    // The parent has the APKs' Java resources already: these elements answer none, so getResources lists each once.
    for (Object e : own) Fields.INITIALIZED.setBoolean(e, true);
  }

  /** Makes one over nothing, in a standby before it waits: the classes of it take 1-2 ms of a launch otherwise. */
  static void warm() throws IllegalAccessException {
    android.content.pm.ApplicationInfo none = new android.content.pm.ApplicationInfo();
    none.sourceDir = none.nativeLibraryDir = "/";
    new AppLoader(none);
  }

  /**
   * {@code Class.getClassLoader()} in the APK's code: the app's own classes have the loader its Context answers, as on a
   * device, where that one defines them. Here the JVM's defines them, and SoLoader threw for one that is not a
   * BaseDexClassLoader.
   */
  public static ClassLoader of(Class<?> c) {
    ClassLoader defining = c.getClassLoader();
    AppLoader app = current;
    return app != null && defining == SYSTEM && AppCallbacks.fromApk(c) ? app.loader : defining;
  }

  /** {@code Proxy.newProxyInstance}: the JVM takes an interface that is not public only with the loader that defines it. */
  public static Object newProxyInstance(ClassLoader loader, Class<?>[] interfaces, java.lang.reflect.InvocationHandler handler) {
    return java.lang.reflect.Proxy.newProxyInstance(isCurrent(loader) ? SYSTEM : loader, interfaces, handler);
  }

  static boolean isCurrent(ClassLoader loader) {
    AppLoader app = current;
    return app != null && app.loader == loader;
  }

  /** Whether this thread is making the app's loader now. */
  static boolean making() {
    return making == Thread.currentThread();
  }

  /** The files on the app's path that are not its own APKs, or null: nearly always, and then this is a field or two read. */
  static Added added() {
    AppLoader a = current;
    if (a == null) return null;
    try {
      Object[] now = (Object[]) Fields.ELEMENTS.get(a.pathList);
      // (Element by element: an array changed in place is the same array.)
      if (now == null || Arrays.equals(now, a.own)) return null;
      return a.sort(now);
    } catch (IllegalAccessException e) {
      throw new IllegalStateException(e);
    }
  }

  /** Is another object once the app has put a file on its path, or taken one off: for what is kept of a class that could not be found. */
  public static Object path() {
    return added();
  }

  private synchronized Added sort(Object[] now) throws IllegalAccessException {
    if (added != null && Arrays.equals(now, seen)) return added;
    List<Object> mine = Arrays.asList(own);
    int at = now.length;
    for (int i = 0; i < now.length && at == now.length; i++) if (mine.contains(now[i])) at = i;
    if (at == now.length) at = 0;  // the app's own are gone from it: its classes are still found first
    List<DexLoading.Opened> first = new ArrayList<>(), last = new ArrayList<>();
    List<Object> elements = new ArrayList<>();
    for (int i = 0; i < now.length; i++) {
      if (now[i] == null || mine.contains(now[i])) continue;
      elements.add(now[i]);
      Object dexFile = Fields.DEX_FILE.get(now[i]);
      if (dexFile != null && Fields.COOKIE.get(dexFile) instanceof DexLoading.Opened o) (i < at ? first : last).add(o);
    }
    added = new Added(List.copyOf(first), List.copyOf(last), elements);
    seen = now.clone();
    if (!first.isEmpty()) ReplacedClasses.note(first);
    return added;
  }

  /** Whether {@code loader} is the app's (or an earlier test's) and the file on its path now: one of its APKs, or one added. */
  static boolean hasOnPath(ClassLoader loader, DexLoading.Opened file) {
    synchronized (ALL) {
      if (!ALL.contains(loader)) return false;
    }
    try {
      for (Object e : (Object[]) Fields.ELEMENTS.get(Fields.PATH_LIST.get(loader))) {
        Object dexFile = e == null ? null : Fields.DEX_FILE.get(e);
        if (dexFile != null && Fields.COOKIE.get(dexFile) == file) return true;
      }
      return false;
    } catch (IllegalAccessException e) {
      throw new IllegalStateException(e);
    }
  }

  /** The files on the app's path, in its order, as their classes for the app's loader: what an added class may name. */
  static List<AppClasses> addedClasses() {
    return withAdded(List.of());
  }

  /** The same with the app's own files where they stand on its path: after those put in front, before those put behind. */
  static List<AppClasses> withAdded(List<AppClasses> own) {
    Added now = added();
    if (now == null) return own;
    List<AppClasses> out = new ArrayList<>();
    addClasses(now.first, out);
    out.addAll(own);
    addClasses(now.last, out);
    return out;
  }

  private static void addClasses(List<DexLoading.Opened> files, List<AppClasses> out) {
    for (DexLoading.Opened o : files) {
      AppClasses c = o.classes(SYSTEM);
      if (c != null) out.add(c);
    }
  }

  /** A library from a folder the app put on its own path, or null: not there, or the path is as it was made. */
  static String addedLibrary(String name) {
    AppLoader a = current;
    if (a == null) return null;
    try {
      if (Fields.LIBRARIES.get(a.pathList) == a.ownLibraries) return null;
    } catch (IllegalAccessException e) {
      throw new IllegalStateException(e);
    }
    String file = DexLoading.findLibrary(a.loader, name);
    return file == null || !file.contains("!/") && (inLibraryDir(Path.of(file)) || ElfLoader.inSyslibDir(Path.of(file))) ? null : file;
  }

  /** Whether the file is in the folder the APK's own libraries are extracted to. */
  static boolean inLibraryDir(Path file) {
    try {
      Path parent = file.getParent();
      return parent != null && Files.isDirectory(parent) && Files.isSameFile(parent, ElfLoader.libraryDir());
    } catch (IOException e) {
      return false;
    }
  }

  /** {@code LoadedApk.getClassLoader()}: the app's own package gets this loader, a plugin's its own, any other Robolectric's answer. */
  @Implements(value = android.app.LoadedApk.class, isInAndroidSdk = false)
  public static class ShadowSimLoadedApk extends org.robolectric.shadows.ShadowLoadedApk {
    @RealObject private android.app.LoadedApk self;
    private volatile AppLoader made;

    @Implementation
    @Override
    public ClassLoader getClassLoader() {
      AppLoader a = made;
      if (a != null) return a.loader;
      ClassLoader system = super.getClassLoader();  // also makes the app's AppComponentFactory, the first time
      android.content.pm.ApplicationInfo app = self.getApplicationInfo();
      String pkg = System.getProperty("apksim.package");
      if (pkg == null || app == null || app.sourceDir == null || !pkg.equals(self.getPackageName())) {
        // createPackageContext of a package that a plugin added: how Google's clients load what they get from Play services.
        ClassLoader plugin = Main.HAS_PLUGINS ? ServicePlugins.loader(self.getPackageName()) : null;
        return plugin != null ? plugin : system;
      }
      synchronized (this) {
        if (made == null) {
          try {
            made = new AppLoader(app);
          } catch (IllegalAccessException e) {
            throw new IllegalStateException(e);
          }
          current = made;
        }
        return made.loader;
      }
    }
  }
}
