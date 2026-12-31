package dev.apksim.art;

import dev.apksim.ArtManifest.Info;
import dev.apksim.ArtManifest.Kind;
import java.util.Objects;
import java.util.Set;

/**
 * The {@code widget} command: the app's home screen widgets, on a home screen that draws them. The command and its screen
 * are the default engine's WidgetScreen, which runs here as guest code (art/kit/build.sh). This is the engine's side of it.
 */
final class ArtWidgets {
  static final String SYSTEM = "Ldev/apksim/WidgetSystem;";
  private static final String SCREEN = "Ldev/apksim/WidgetScreen;";
  private static final String HOME = "dev.apksim.WidgetScreen$HomeActivity";
  private static final int NEW_TASK = 0x10000000;
  /** MULTIPLE_TASK, NEW_DOCUMENT, CLEAR_TASK, CLEAR_TOP and REORDER_TO_FRONT. */
  private static final int OTHER = 0x08000000 | 0x00080000 | 0x00008000 | 0x04000000 | 0x00020000;

  private ArtWidgets() {}

  /** On the main thread, outside any guest call. */
  static String command(Vm vm, String arg) {
    Framework fw = vm.framework;
    String[] words = arg.isBlank() ? new String[0] : arg.trim().split("\\s+");
    Object[] all = (Object[]) Interpreter.newArray(vm, "[Ljava/lang/String;", words.length + 1);
    all[0] = "widget";
    System.arraycopy(words, 0, all, 1, words.length);
    Screen top = fw.stack.peek();
    String answer = (String) vm.callStatic(SYSTEM, "command", "(Landroid/app/Application;Landroid/app/Activity;[Ljava/lang/String;)Ljava/lang/String;",
        fw.app, top == null ? null : top.activity, all);
    fw.tick(); // the home screen starts now, so that a `settle` after this waits for it
    return answer;
  }

  /** `restart` has closed the app's activities. */
  static void restarted(Vm vm) {
    if (vm.known(SCREEN)) vm.callStatic(SCREEN, "restarted", "()V");
  }

  /** WidgetSystem's native methods. */
  static Object call(Vm vm, String key, Object[] a) {
    return switch (key) {
      case "testRun()Z" -> vm.instrumentation != null ? 1 : 0;
      case "declare(Ljava/lang/String;I)V" -> {
        vm.framework.manifest.addActivity((String) a[0], (int) a[1]);
        yield null;
      }
      default -> throw new IllegalArgumentException(key);
    };
  }

  /** What TASK was started with: after a process-only launch that is the home screen's, and the app's is that of its first screen. */
  private static Intents base(Framework fw, AppTask task) {
    Intents base = Intents.of(task.intent);
    if (!launchers(base)) return base;
    for (Screen s : fw.stack) if (!s.finishing && !launchers(Intents.of(s.launched))) base = Intents.of(s.launched);  // top first
    return base;
  }

  /** Of the launcher's task on a device: the home screen, and a widget's settings. */
  private static boolean launchers(Intents i) {
    return i.component != null && i.component.name().equals(HOME) || "android.appwidget.action.APPWIDGET_CONFIGURE".equals(i.action);
  }

  /**
   * A widget that opens the app with the intent its task was started with (the launcher's, mostly) brings that task back as the
   * user left it, whichever of its screens is there now, and the home screen is no longer over it. As the default engine's
   * AppTasks.bringsToFront: any other start is one. A singleTask activity gets it, and CLEAR_TOP ends those above.
   */
  static boolean leavesHome(Framework fw, Intents i, String name, int mode, int request) {
    Screen top = fw.stack.peek();
    if (request >= 0 || top == null || top.finishing || !top.name().equals(HOME) || mode >= 2 || (i.flags & (NEW_TASK | OTHER)) != NEW_TASK) return false;
    Intents base = base(fw, top.task);
    if (base.component == null || !activity(fw, base.component.name()).equals(name) || !Objects.equals(base.action, i.action) || !Objects.equals(base.data, i.data)
        || !Objects.equals(base.mimeType, i.mimeType) || !Objects.equals(base.identifier, i.identifier) || !categories(base).equals(categories(i))) return false;
    for (Screen s : fw.stack) {
      if (s == top || s.finishing) continue;
      top.finish();
      return true;
    }
    return false;
  }

  /** The class of the component NAME, which may be an alias. */
  private static String activity(Framework fw, String name) {
    Info info = fw.manifest.component(Kind.ACTIVITY, name);
    return info == null || info.target() == null ? name : info.target();
  }

  /** The app's screen that the home screen in front covers, or null: there is none, or no home screen. */
  static Screen under(Framework fw) {
    Screen top = fw.stack.peek();
    if (top == null || top.finishing || !top.name().equals(HOME)) return null;
    for (Screen s : fw.stack) if (s != top && !s.finishing) return s;
    return null;
  }

  private static Set<String> categories(Intents i) {
    return i.categories == null ? Set.of() : i.categories;
  }
}
