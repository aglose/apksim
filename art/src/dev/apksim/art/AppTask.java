package dev.apksim.art;

import dev.apksim.ArtManifest.Info;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** A task outlives a recreation. Its handles never refer to a subsequent launch. */
final class AppTask {
  final int id;
  /** What its first screen was started with, which may be gone. Of the app's screens: not the widgets' home screen ({@link ArtWidgets#joined}). */
  Obj base;
  private volatile boolean removed;

  private AppTask(int id, Obj intent) {
    this.id = id;
    base = Intents.copy(intent);
  }

  static AppTask current(Framework fw) {
    Screen top = fw.stack.peek();
    return top == null || top.task == null || top.task.removed ? null : top.task;
  }

  /**
   * The task that a start goes to if no screen is left when it is made, settled as the app asks for it, as AOSP 16's ActivityStarter does:
   * the one of a screen that is not finishing; else, without NEW_TASK, the caller's own, although it finishes (computeTargetTask); else a new one, null.
   */
  static AppTask asked(Framework fw, Screen from, int flags) {
    while (from != null && from.parent != null) from = from.parent;
    if (from != null && !fw.stack.contains(from)) from = null;
    if (from != null && (!from.finishing || (flags & Launches.NEW_TASK) == 0)) return from.task;
    return alive(fw);
  }

  /** The one of the top screen that is not finishing, or null. */
  private static AppTask alive(Framework fw) {
    for (Screen s : fw.stack) if (!s.finishing && !s.task.removed) return s.task;
    return null;
  }

  static AppTask join(Framework fw, Screen screen, AppTask asked) {
    AppTask task = alive(fw);
    if (task == null) task = asked;
    if (task == null || task.removed) return new AppTask(++fw.lastTaskId, screen.launched);
    ArtWidgets.joined(fw, task, screen);
    return task;
  }

  /**
   * The task a device would have a screen in, where apksim has one for all: what ends several screens keeps to it. As the default
   * engine's AppTasks.Border, settled as the screen starts.
   */
  static final class Border {
    /** The class of the first one in it, which may be gone, and its affinity, or null. */
    final String root, affinity;
    /** A document's, a singleInstance activity's or the widgets' home screen's: no other start looks for it. */
    final boolean closed;

    Border(String root, String affinity, boolean closed) {
      this.root = root;
      this.affinity = affinity;
      this.closed = closed;
    }
  }

  /** The start that navigateUpTo makes for the parent, as the default engine's AppTasks.Up has it. */
  static final class Up {
    Screen parent;
    /** Whether all over the one that the intent is for goes, or stays and is under it then (REORDER_TO_FRONT), and whether one that is there takes the intent. */
    final boolean clears, stays, takes;
    /** Whether the parent hears of a cancelled result for the request 0: for a device it is who asked for the start, with that number. */
    final boolean answered;

    Up(Framework fw, Screen parent, Info found, int flags) {
      this.parent = parent;
      Info info = declared(fw, found);
      int mode = info == null ? 0 : info.launchMode();
      boolean newTask = (flags & Launches.NEW_TASK) != 0, several = (flags & Launches.MULTIPLE_TASK) != 0;
      boolean document = Launches.apart(info, flags) && !several;  // the parent is the document that it looks for
      boolean elsewhere = newTask && several && mode <= 1;
      clears = !elsewhere && (document || mode > 1 || (flags & Launches.CLEAR_TOP) != 0);
      stays = !elsewhere && !clears && (flags & Launches.REORDER) != 0;
      takes = stays || !elsewhere && (document || mode != 0 || (flags & Launches.SINGLE_TOP) != 0);
      answered = !stays && (newTask || mode == 4 || !clears);
    }
  }

  /** One start of a startActivities: each but the first is asked for by what the one before it made. */
  static final class Turn {
    final Turn after;
    Border made;
    boolean madeAlone;

    Turn(Turn after) { this.after = after; }
  }

  /** Of the startActivities under way on this thread: the last start so far. */
  static final ThreadLocal<Turn[]> SEVERAL = new ThreadLocal<>();

  static void several(Runnable starts) {
    Turn[] before = SEVERAL.get();
    SEVERAL.set(new Turn[1]);
    try {
      starts.run();
    } finally {
      SEVERAL.set(before);
    }
  }

  /**
   * As AOSP's ActivityStarter: that of the one that asked for it, also when that one has finished, or else of the one on top. One
   * started with NEW_TASK, by no activity, by a singleInstance one, or a singleTask one not for a result, is in the task whose root has its class,
   * or else its affinity, or else in a new one; a task with a singleInstance one on top is passed over. MULTIPLE_TASK makes a new
   * one at once. A document and a singleInstance one have their own.
   */
  static Border border(Framework fw, Screen screen, Framework.Start start) {
    Screen from = start.from();
    while (from != null && from.parent != null) from = from.parent;
    Info info = declared(fw, start.info());
    int flags = Intents.of(screen.launched).flags, mode = info == null ? 0 : info.launchMode();
    Turn turn = start.turn(), before = turn == null ? null : turn.after;
    boolean newTask = (flags & Launches.NEW_TASK) != 0 || from == null && before == null;  // a device adds it where no activity asks
    // One that waits for a result has the screen in its own task, also where another than it is to answer.
    boolean result = from != null && !newTask && (start.request() >= 0 || (flags & Launches.FORWARD) != 0 && from.answers);
    screen.answers = result;
    boolean own = !result && Launches.apart(info, flags);
    boolean closed = home(screen) || !result && mode == 3 || own && Launches.document(info, flags);
    String name = screen.name(), affinity = home(screen) ? null : Packages.affinity(fw, info);
    Map<Border, Screen> open = new LinkedHashMap<>();  // the one on top first, each with its top screen
    for (Screen s : fw.stack) if (s != screen && !s.finishing && s.border != null) open.putIfAbsent(s.border, s);
    Border by = before != null ? before.made : from == null ? null : from.border;
    boolean alone = before != null ? before.madeAlone : alone(fw, from), atHome = before == null && from != null && home(from);
    if (by == null && !open.isEmpty()) {
      by = open.keySet().iterator().next();
      atHome = by.root.equals(ArtWidgets.HOME);
    }
    boolean looks = newTask || mode >= 2 || alone || atHome;
    Border in = closed || own ? null : result || !looks ? by : null;
    if (in == null && !closed && !own) {
      for (Map.Entry<Border, Screen> entry : open.entrySet()) {
        Border b = entry.getKey();
        if (b.closed || alone(fw, entry.getValue())) continue;
        if (b.root.equals(name)) {
          in = b;
          break;
        }
        if (in == null && affinity != null && affinity.equals(b.affinity) && mode != 4) in = b;  // (4, singleInstancePerTask, is always a root)
      }
    }
    if (in == null) in = new Border(name, affinity, closed);
    if (turn != null) {
      turn.made = in;
      turn.madeAlone = mode == 3;
    }
    return in;
  }

  /** Whether it is a singleInstance one. */
  private static boolean alone(Framework fw, Screen screen) {
    Info info = screen == null ? null : declared(fw, screen.info);
    return info != null && info.launchMode() == 3;
  }

  /** Whether it is the home screen with the widgets. */
  private static boolean home(Screen screen) {
    return screen.name().equals(ArtWidgets.HOME);
  }

  /** What the manifest says of it, an alias's activity for the alias. */
  private static Info declared(Framework fw, Info info) {
    return info == null || info.target() == null ? info : fw.manifest.component(Kind.ACTIVITY, info.target());
  }

  static List<Obj> handles(Vm vm) {
    var result = new ArrayList<Obj>();
    AppTask task = current(vm.framework);
    if (task != null) {
      Obj handle = vm.allocate("Landroid/app/ActivityManager$AppTask;");
      handle.data = task;
      result.add(handle);
    }
    return result;
  }

  void exclude(boolean value) {
    if (value) Intents.of(base).flags |= 0x00800000;
    else Intents.of(base).flags &= ~0x00800000;
  }

  void remove(Framework fw) {
    removed = true;
    Runnable close = () -> {
      for (Screen s : List.copyOf(fw.stack)) if (s.task == this) s.finish();
    };
    if (fw.vm.threads.isMain()) close.run();
    else fw.loopers.postMain(close);
  }
}
