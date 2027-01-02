package dev.apksim.art;

import dev.apksim.ArtManifest;
import dev.apksim.art.Vm.Obj;
import java.awt.image.BufferedImage;
import java.io.IOException;
import java.io.PrintWriter;
import java.io.StringWriter;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Objects;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.LongSupplier;

/**
 * Android entry points for the interpreter. One instance per app. UI callbacks and input run
 * on the main thread. Each HandlerThread dispatches its own queue through Loopers.
 */
final class Framework {
  static final String BASE_STATE = "Landroid/view/View$BaseSavedState;";
  static final String ABS_STATE = "Landroid/view/AbsSavedState;";
  static final String ACTIVITY = "Landroid/app/Activity;";
  static final String APPLICATION = "Landroid/app/Application;";
  static final String VIEW = "Landroid/view/View;";
  static final String EVENT = "Landroid/view/KeyEvent;";
  static final String INSETS = "Landroid/view/WindowInsets;";
  static final String CONTROLLER = "Landroid/view/WindowInsetsController;";
  static final String DIALOG = "Landroid/app/AlertDialog;";
  static final String BUILDER = "Landroid/app/AlertDialog$Builder;";
  static final String COMPONENT = "Landroid/content/ComponentName;";
  static final String FRAME = "Landroid/widget/FrameLayout;";

  /**
   * What to start: null info for a system screen, or without a manifest. TASK: {@link AppTask#asked}. TURN: with startActivities,
   * its place among those, else null. UP: with navigateUpTo, what it is started for, else null.
   */
  record Start(Obj intent, ArtManifest.Info info, int request, Screen from, int peerToken, AppTask task, AppTask.Turn turn, AppTask.Up up) {
    Start(Obj intent, ArtManifest.Info info, int request, Screen from) { this(intent, info, request, from, 0, null, null, null); }
    Start(Obj intent, ArtManifest.Info info, int request, Screen from, int peerToken) { this(intent, info, request, from, peerToken, null, null, null); }
  }
  PeerApps peers;
  int lastTaskId;
  final ArrayDeque<Start> pending = new ArrayDeque<>();
  final ArrayDeque<Screen> closing = new ArrayDeque<>();
  final Loopers loopers;
  final Ime input;
  private final FrameCallbacks frameCallbacks = new FrameCallbacks();
  final GuestGraphics graphics;
  void invalidate() { dirty = true; }
  private final java.util.concurrent.atomic.AtomicBoolean posted = new java.util.concurrent.atomic.AtomicBoolean();
  /** A pre-draw listener has cancelled the last frame, as Flutter's does until its engine has drawn. It is tried again at the next one. */
  boolean held;
  // System.nanoTime(), which guest java.lang.System and translated CLOCK_MONOTONIC have, and what a test run skipped.
  private final LongSupplier wallClock = () -> wallNanos() / 1_000_000L;
  /** A test run's clock skips time in which the app has nothing to do. The guest's System.nanoTime does not. */
  boolean skipsIdle;
  private final java.util.concurrent.atomic.AtomicLong skippedNs = new java.util.concurrent.atomic.AtomicLong();
  final int displayHz = 120;
  volatile int maxFps = displayHz;
  private long lastFrameNs = Long.MIN_VALUE, nextFrameNs = Long.MIN_VALUE;

  long frameNanos() { return 1_000_000_000L / Math.max(1, maxFps); }
  long displayFrameNanos() { return 1_000_000_000L / Math.max(1, displayHz); }

  void setMaxFps(int fps) {
    if (fps < 1 || fps > 120) throw new IllegalArgumentException("max fps: " + fps + " (1-120)");
    if (fps == maxFps) return;
    maxFps = fps;
    frameCallbacks.rateChanged();
    animators.rateChanged();
    if (lastFrameNs != Long.MIN_VALUE) nextFrameNs = nextVsync(lastFrameNs);
    vm.wakeMain();
  }

  void surfacePosted() {
    if (!posted.getAndSet(true)) vm.wakeup.run();
  }
  final Database database = new Database();
  final Windows windows;
  final Animators animators;
  /** The error bubble of a text field, and the toast on the screen. */
  Popups errorPopup;
  Popups.Toast toast;
  final Commands commands;
  final AccessPrompts prompts;
  /** Top first. Any thread may read it, and walks it as it was: the main one puts another in its place ({@link #change}). */
  volatile ArrayDeque<Screen> stack = new ArrayDeque<>();
  final Vm vm;
  final AndroidContext context;
  ArtManifest manifest;
  ServicePlugins plugins;
  GuestPlugins.Installed guestPlugins;
  Object app;
  final List<Object> componentCallbacks = new java.util.concurrent.CopyOnWriteArrayList<>();
  final List<Object> applicationCallbacks = new ArrayList<>();
  dev.apksim.DeviceProfile profile = dev.apksim.DeviceProfile.find("phone");
  int rotation, dpi = Configs.DPI;
  float fontScale = 1, animScale = 1;
  int modeType() { return tv ? 4 : profile.watch() ? 6 : profile.auto() ? 3 : 1; }
  boolean tv, noActivity, snapshot, recordAttributes, realtimeClock;
  String launchDescriptor;
  java.util.Map<String, ?> launchFlags = java.util.Map.of();
  int width = 822, height = 1782;
  volatile boolean dirty;
  boolean ime, soft, logs = true;
  private boolean inFrame;
  volatile boolean drawingEnabled = true;
  int frames;
  final AtomicInteger nextViewId = new AtomicInteger(1);
  volatile boolean modalAttached;
  final Behind behind = new Behind(this);
  Runnable onCancelInput; // a press on a button of the stream's bar is not the app's, so its owner drops it
  final ArtLauncher launcher;

  Framework(Vm vm, String packageName) {
    this.vm = vm;
    this.launcher = new ArtLauncher(this);
    gaps = new ArtGaps(vm);
    Views.hosts();
    windows = new Windows(this);
    commands = new Commands(this);
    prompts = new AccessPrompts(this);
    loopers = new Loopers(vm);
    input = new Ime(this, vm);
    graphics = new GuestGraphics(vm);
    animators = new Animators(vm);
    context = new AndroidContext(vm, packageName);
  }

  /** Every change of the stack, which another thread sees whole or not at all. Main thread. */
  void change(java.util.function.Consumer<ArrayDeque<Screen>> how) {
    ArrayDeque<Screen> next = new ArrayDeque<>(stack);
    how.accept(next);
    stack = next;
  }

  void toFront(Screen screen) { change(s -> { s.remove(screen); s.push(screen); }); }

  void device(String name) {
    DisplayControls.device(this, name);
  }

  int targetSdk() { return manifest != null && manifest.targetSdk() > 0 ? manifest.targetSdk() : 37; }
  /** Without android:supportsRtl an app stays left to right, and start and end only stand in for a left or right that is not given. */
  boolean relative() { return manifest == null || manifest.targetSdk() >= 17 && (manifest.appFlags() & 0x400000) != 0; }
  boolean rtl() { return forcedRtl || Table.rtl(vm.resources.locale()); }
  /** `debug rtl on`: every language is laid out right to left. */
  private volatile boolean forcedRtl;
  boolean forcedRtl() { return forcedRtl; }
  void forceRtl(boolean on) {
    forcedRtl = on;
    ArtProps.of(vm).put("debug.force_rtl", String.valueOf(on));
  }
  int nextViewId() { return nextViewId.getAndUpdate(id -> id == 0xffffff ? 1 : id + 1); }

  /** The on-screen keyboard is asked for or dismissed. It needs a field to type into. */
  void keyboard(boolean show) {
    boolean next = show && soft && input.wanted();
    if (next == ime) return;
    ime = next;
    invalidate();
  }

  /** Input focus moved in a window. */
  void focusChanged(Win win) {
    if (win == windows.active || windows.active == null && win == windows.top()) input.focusChanged();
  }

  void application(String descriptor) {
    create(descriptor);
    startApplication();
  }

  /** The application, attached: all that Instrumentation.newApplication does. */
  void create(String descriptor) {
    app = descriptor == null ? vm.construct(APPLICATION)
        : Factory.make(vm, ArtManifest.Kind.APPLICATION, descriptor.substring(1, descriptor.length() - 1).replace('/', '.'), null);
    Obj base = vm.allocate("Landroid/content/Context;");
    if (manifest != null && manifest.appInfo() != null) {
      Themes.set(base, manifest.appInfo().theme());
      Themes.set((Obj) app, manifest.appInfo().theme());
    }
    vm.call(app, "attachBaseContext", "(Landroid/content/Context;)V", base);
  }

  /** Its providers and its onCreate, and between them a test run's own runner's, as ActivityThread.handleBindApplication has it. */
  void startApplication() {
    if (plugins != null) plugins.install();
    if (guestPlugins != null) guestPlugins.install();
    Providers.start(vm);
    if (vm.processes != null) vm.processes.ready();
    if (vm.instrumentation != null) vm.instrumentation.created(vm);
    if (vm.instrumentation != null) vm.instrumentation.application(vm, app, "PRE_ON_CREATE");
    if (vm.instrumentation == null || !vm.instrumentation.calls(vm, "callApplicationOnCreate", "(Landroid/app/Application;)V", app))
      vm.call(app, "onCreate", "()V");
    if (vm.instrumentation != null) vm.instrumentation.application(vm, app, "CREATED");
  }

  void launch(String descriptor) {
    launch(descriptor, java.util.Map.of());
  }

  /** The first activity, by the descriptor of its manifest name, which may be an alias. */
  void launch(String descriptor, java.util.Map<String, ?> flags) {
    launchDescriptor = descriptor;
    launchFlags = flags == null ? java.util.Map.of() : java.util.Map.copyOf(flags);
    if (app == null) application(null);
    String name = descriptor.substring(1, descriptor.length() - 1).replace('/', '.');
    ArtManifest.Info info = manifest == null ? null : manifest.component(false, name);
    String category = info == null ? null : manifest.startCategory(info);
    Obj intent = category != null ? Intents.launcher(name, context.pkg, category) : Intents.explicit(context.pkg, name);
    launchFlags.forEach((key, value) -> {
      if (value instanceof Boolean b) vm.call(intent, "putExtra", "(Ljava/lang/String;Z)Landroid/content/Intent;", key, bit(b));
      else vm.call(intent, "putExtra", "(Ljava/lang/String;Ljava/lang/String;)Landroid/content/Intent;", key, value);
    });
    start(new Start(intent, info, -1, null), null, null, null);
    tick();
  }

  void pause(Screen s) {
    if (s.resumed) {
      if (s.remote != null) {
        if (!s.remoteEnded) vm.processes.screen(s, "pause", null, 0, 0);
        s.resumed = false;
        return;
      }
      if (s.leaving) {
        s.leaving = false;
        vm.call(s.activity, "onUserInteraction", "()V");
        s.lifecycle.call("UserLeaving", null);
      }
      s.windowFocus(false);
      s.lifecycle.run("Pause", null);
      s.resumed = false;
    }
  }

  void stop(Screen s) { stop(s, true); }

  private void stop(Screen s, boolean saveState) {
    if (s.started) {
      if (s.remote != null) {
        if (!s.remoteEnded) vm.processes.screen(s, "stop", null, 0, 0);
        s.started = false;
        return;
      }
      // An activity that may come back is asked for its state: before onStop until Android 9, after it since.
      boolean early = targetSdk() < 28;
      if (early) save(s);
      s.lifecycle.run("Stop", null);
      if (!early && saveState) save(s);
      s.shown(false);
      s.started = false;
    }
  }

  private void save(Screen s) {
    if (s.finishing) return;
    s.saved = vm.construct(Extras.BUNDLE);
    s.lifecycle.run("SaveInstanceState", s.saved);
  }

  /** An activity that was stopped is shown again. */
  void restart(Screen s) {
    if (s.started || s.finishing) return;
    if (s.remote != null) {
      if (s.remoteEnded) return;
      vm.processes.screen(s, "start", null, 0, 0);
      s.started = true;
      return;
    }
    s.lifecycle.call("Restart", null);
    if (s.finishing) return; // as ActivityThread.handleStartActivity: one that has finished is not started
    s.lifecycle.run("Start", null);
    s.started = true;
    s.shown(true);
  }

  /** Everyone whom the system tells that memory is wanted. */
  List<Object> trimmed() {
    List<Object> all = new ArrayList<>(List.of(app));
    for (Screen s : stack) if (s.remote == null) all.add(s.activity);
    all.addAll(componentCallbacks);
    all.addAll(Services.of(vm).all());
    all.addAll(Providers.of(vm).all());
    return all;
  }

  void resume(Screen s) {
    if (!s.finishing) {
      boolean front = stack.peek() == s; // else it is resumed in passing, as when a covered one is recreated: its results wait
      if (s.remote != null) {
        if (front) deliver(s);
        vm.processes.screen(s, "resume", null, 0, 0);
        s.resumed = s.started = true;
        return;
      }
      s.saved = null;
      if (front) deliver(s);
      if (s.finishing) return; // in its onActivityResult
      s.lifecycle.run("Resume", null);
      vm.call(s.activity, "onPostResume", "()V");
      s.resumed = true;
      s.shown(true);
      s.windowFocus(true);
    }
  }

  // Never start an activity reentrantly inside onCreate or a click listener.
  void start(Start launch, Obj saved, Object retained, Object kept) {
    start(launch, saved, retained, kept, null);
  }

  private Screen start(Start launch, Obj saved, Object retained, Object kept, Screen replaced) {
    String name = Intents.of(launch.intent).component.name();
    ArtManifest.Info info = launch.info;
    if (info != null && info.target() != null) name = info.target();
    String target = "L" + name.replace('.', '/') + ";";
    Screen old = replaced == null ? stack.peek() : null;
    if (old != null) pause(old);
    Intents.arrived(vm, launch.intent, vm.loaders.app());
    boolean remote = vm.processes != null && vm.processes.away(info);
    Obj activity = remote ? new Obj(target) : Factory.make(vm, ArtManifest.Kind.ACTIVITY, name, launch.intent);
    if (!vm.isInstance(activity, ACTIVITY)) throw new IllegalArgumentException("Not an Activity: " + target);
    Screen screen = new Screen(this, activity, launch.intent);
    screen.task = replaced == null ? AppTask.join(this, screen, launch.task) : replaced.task;
    screen.border = replaced == null ? AppTask.border(this, screen, launch) : replaced.border;
    if (replaced != null) screen.answers = replaced.answers;
    screen.info = info;
    screen.request = launch.request;
    screen.caller = launch.from;
    screen.peerToken = launch.peerToken;
    screen.retained = retained;
    screen.lifecycle.kept = kept;
    lastStarted = screen;
    if (replaced == null) change(s -> s.push(screen));
    else replace(replaced, screen);
    if (replaced != null) screen.results.addAll(replaced.results); // it hears them before it resumes in front
    if (remote) {
      screen.started = screen.resumed = true;
      vm.processes.launch(screen);
    } else {
      if (vm.processes != null) screen.processId = replaced == null ? vm.processes.creatingScreen : replaced.processId;
      vm.call(activity, "attachBaseContext", "(Landroid/content/Context;)V", Contexts.activityBase(vm));
      screen.lifecycle.run("Create", saved);
      if (!screen.finishing) {
        screen.lifecycle.run("Start", null);
        screen.started = true;
        if (saved != null) screen.lifecycle.call("RestoreInstanceState", saved);
        screen.lifecycle.call("PostCreate", saved);
        resume(screen);
      } else screen.recreate = false; // only one that was started is made again
    }
    if (old != null && !screen.finishing && covers(screen)) {
      // An opaque window also covers activities left visible below a floating one.
      // Instrumentation can temporarily cover the target to stop or finish it. It remains in
      // memory, so defer a post-stop state capture until a replacement actually needs it.
      boolean temporary = launch.from == null && Launches.ofTest(this, name);
      for (Screen below : List.copyOf(stack)) if (below != screen && below.started) stop(below, !temporary);
    }
    dirty = true;
    if (tv) windows.touchMode = false;
    if (vm.processes != null && (remote || old != null && old.remote != null)) vm.processes.processStateChanged();
    return screen;
  }

  /** Whether nothing below it is seen. */
  boolean covers(Screen s) { return !s.translucent() && (manifest == null || !manifest.dialog(s.activity.type)); }

  /** Keep a covered activity's slot and direct results to its replacement, even for a launch still on the queue. */
  private void replace(Screen old, Screen next) {
    next.place = old.place; // before the stack has it: another thread may end it from there
    next.place.set(next);
    change(s -> {
      for (int i = s.size(); i > 0; i--) {
        Screen entry = s.removeFirst();
        if (entry.caller == old) entry.caller = next;
        s.addLast(entry == old ? next : entry);
      }
    });
    for (int i = pending.size(); i > 0; i--) {
      Start entry = pending.removeFirst();
      if (entry.up != null && entry.up.parent == old) entry.up.parent = next;
      pending.addLast(entry.from == old ? new Start(entry.intent, entry.info, entry.request, next, entry.peerToken, entry.task, entry.turn, entry.up) : entry);
    }
    next.noHistory = old.noHistory;
    next.peerToken = old.peerToken;
    next.showWhenLocked = old.showWhenLocked;
    next.inheritShowWhenLocked = old.inheritShowWhenLocked;
    if (peers != null) peers.replace(old, next);
    prompts.replace(old, next);
  }

  /** The control command is a configuration change for the whole stack. Activity.recreate targets just its caller. */
  void recreateStack() {
    for (Screen screen : List.copyOf(stack)) {
      if (screen.finishing) continue;
      screen.recreate = true;
      recreate(screen);
    }
  }

  private void recreate(Screen screen) {
    if (screen.remote != null) { screen.recreate = false; return; }
    boolean covered = stack.element() != screen, visible = screen.started;
    pause(screen);
    stop(screen);
    if (screen.saved == null) save(screen); // stopped under an instrumentation window
    Obj saved = screen.saved;
    Object retained = screen.forgotten ? null : vm.call(screen.activity, "onRetainNonConfigurationInstance", "()Ljava/lang/Object;");
    Object kept = screen.forgotten ? null : screen.lifecycle.keep();
    screen.lifecycle.run("Destroy", null);
    screen.closeWindows();
    screen.ended = true;
    Screen next = start(new Start(screen.launched, screen.info, screen.request, screen.caller), saved, retained, kept, screen);
    if (covered) {
      pause(next);
      if (!visible) stop(next);
    }
    if (screen.finishing) screen.finish(); // it finished meanwhile, in its onDestroy for one: the new one goes
  }

  /** Results reach their activity before it resumes. */
  void deliver(Screen screen) {
    while (!screen.results.isEmpty()) {
      Result r = screen.results.remove();
      if (screen.remote != null) {
        vm.processes.screen(screen, "result", r.data, r.request, r.code);
        continue;
      }
      Intents.arrived(vm, r.data, vm.loaders.app());
      if (!screen.lifecycle.result(r.request, r.code, r.data)) vm.call(screen.activity, "onActivityResult", "(IILandroid/content/Intent;)V", r.request, r.code, r.data);
    }
  }

  /** A caller on another thread may already have the old screen when it is replaced. Resolve it only on the main thread. */
  void postAnswer(Screen to, Result result) {
    loopers.postMain(() -> answer(to.now(), result));
  }

  /** A result that comes while its activity may be the one in front, which is paused to hear it. */
  void answer(Screen screen, Result result) {
    if (screen.finishing || !stack.contains(screen)) return;
    screen.results.add(result);
    if (!screen.resumed) return;
    pause(screen);
    resume(screen);
  }
  record Result(int request, int code, Obj data) {}

  /** One that {@link #destroy} has taken off the stack and that still hears of its end, and the stack with it, top first. Main thread. */
  private Screen leaving;
  private List<Screen> leavingFrom;

  /** The stack, top first, and as it was with SCREEN while that one leaves it. */
  List<Screen> stackOf(Screen screen) {
    List<Screen> from = leavingFrom; // another thread may ask
    return from != null && screen == leaving ? from : List.copyOf(stack);
  }

  /**
   * SCREENS, or those in their place, finish. From another thread, too, they are finishing at once, as on a device, so that a
   * start right after joins none of them. The main one then takes all of them together, and none comes up in between.
   */
  void finish(List<Screen> screens) {
    List<Screen> ending = new ArrayList<>();
    for (Screen s : screens) {
      Screen now = s.ending();
      if (now.finishes()) ending.add(now);
    }
    if (ending.isEmpty()) return;
    if (vm.threads.isMain()) closing.addAll(ending);
    else loopers.postMain(() -> closing.addAll(ending));
  }

  void destroy(Screen screen) {
    screen = screen.ending(); // it may have been made again since
    if (screen.ended) return; // a start that cleared its task, or came back to one below it, was first
    if (vm.bundles != null) vm.bundles.finishing(vm, screen);
    boolean foreground = stack.peek() == screen;
    leavingFrom = List.copyOf(stack);
    leaving = screen;
    screen.finishing = true;
    screen.recreate = false;
    pause(screen);
    Screen gone = screen;
    change(s -> s.remove(gone));
    screen.ended = true;
    screen.place.set(null); // an old one that the app leaks keeps no other
    if (screen.remote != null) {
      if (!screen.remoteEnded) vm.processes.screen(screen, "destroy", null, 0, 0);
      screen.remoteEnded = true;
    } else if (screen.processId != 0) vm.processes.event(screen, true);
    if (screen.request >= 0) {
      Screen caller = screen.caller != null ? screen.caller : stack.peek();
      if (caller != null && !caller.finishing) caller.results.add(new Result(screen.request, screen.result, screen.resultData));
    }
    if (foreground) {
      ime = false;
      Screen next = stack.peek();
      if (next != null && next.finishing) next.recreate = false; // its configuration changed while it was covered, and it does not come back
      // A child waits for the hub to deliver the result and choose the next activity.
      if (behind.locked) behind.cover();
      else if (next != null && !next.finishing && !behind.away && (vm.processes == null || !vm.processes.isOther())) {
        if (next.recreate) recreate(next); // its configuration changed while it was covered
        else {
          // A stopped activity uncovered under a floating one returns to paused through
          // restart, start, resume and pause, as in ActivityThread's transaction lifecycle.
          for (Screen below : List.copyOf(stack)) {
            if (below.finishing) continue;
            if (below == next || !below.started) {
              restart(below);
              resume(below);
              if (below != next) pause(below);
            }
            if (!below.translucent()) break;
          }
        }
      }
      dirty = true;
    }
    stop(screen);
    if (vm.processes != null) vm.processes.processStateChanged();
    if (!screen.remoteEnded) {
      screen.lifecycle.run("Destroy", null);
      screen.closeWindows();
      if (Camera.enabled(vm)) Camera.of(vm).destroy(screen);
    }
    leaving = null;
    leavingFrom = null;
    if (peers != null) peers.finished(screen);
    prompts.finished(screen);
    if (stack.isEmpty() && launcher.enabled() && !behind.locked) launcher.showDefault(); // else once it is unlocked
  }

  Screen lastStarted;
  boolean finished() { return !noActivity && !launcher.enabled() && stack.isEmpty(); }
  int frames() { return frames; }
  final FramePace pace = new FramePace();

  BufferedImage render() {
    if (launcher.isShown()) return launcher.render();
    if (plugins != null && plugins.showingWear()) return plugins.renderWear(width, height);
    return windows.render();
  }

  int imeInset() { return ime ? height / 3 : 0; }


  /** The display shows one frame per refresh, so a change made while drawing waits for the next. After a pause a frame is due at once. */
  private boolean frameDue(long nowNs) { return frames == 0 || nowNs >= nextFrameNs; }

  // Choreographer schedules on the display grid. Starting a separate period from each draw
  // would let a frame callback post a message that runs before its traversal.
  private long nextVsync(long nowNs) {
    long period = frameNanos();
    return (nowNs / period + 1) * period;
  }

  long nextDelayNanos() {
    long nowNs = nowNanos();
    boolean hasSurface = !stack.isEmpty() || launcher.isShown();
    boolean due = dirty && hasSurface && frameDue(nowNs);
    if (due || modalAttached || !pending.isEmpty() || !closing.isEmpty() || !stack.isEmpty() && !behind.away && stack.element().recreate) return 0;
    long delayNs = Math.min(animators.delayNanos(nowNs), loopers.delayNanos(nowNs));
    if (dirty && hasSurface) delayNs = Math.min(delayNs, Math.max(0, nextFrameNs - nowNs));
    if (held) {
      long heldDue = lastFrameNs == Long.MIN_VALUE ? nowNs : lastFrameNs + frameNanos();
      delayNs = Math.min(delayNs, Math.max(0, heldDue - nowNs));
    }
    if (delayNs > 2 * frameNanos()) pace.idle();
    return delayNs;
  }

  long nextDelay() {
    long ns = nextDelayNanos();
    return ns <= 0 ? 0 : (ns + 999_999L) / 1_000_000L;
  }

  long nextSettleDelay() {
    long nowNs = nowNanos();
    boolean hasSurface = !stack.isEmpty() || launcher.isShown();
    boolean due = dirty && hasSurface && frameDue(nowNs);
    if (due || modalAttached || !pending.isEmpty() || !closing.isEmpty() || !stack.isEmpty() && !behind.away && stack.element().recreate) return 0;
    long delayNs = Math.min(animators.delayNanos(nowNs), loopers.delayForSettleNanos(nowNs));
    if (dirty && hasSurface) delayNs = Math.min(delayNs, Math.max(0, nextFrameNs - nowNs));
    if (held) {
      long heldDue = lastFrameNs == Long.MIN_VALUE ? nowNs : lastFrameNs + frameNanos();
      delayNs = Math.min(delayNs, Math.max(0, heldDue - nowNs));
    }
    return delayNs <= 0 ? 0 : (delayNs + 999_999L) / 1_000_000L;
  }

  private void leaveLauncher() {
    launcher.leave();
    behind.away = false;
    behind.unlock();
  }

  void closeAll() {
    leaveLauncher();
    pending.clear();
    closing.clear();
    while (!stack.isEmpty()) {
      Screen top = stack.peek();
      top.finishing = true;
      destroy(top);
    }
  }

  void cancelStreamInput() { if (onCancelInput != null) onCancelInput.run(); }

  void clearForRestart() {
    // A touch or drag left open ends with its windows, so that the new screen gets the next one from its beginning.
    commands.cancelInput();
    windows.cancelInput();
    cancelStreamInput();
    commands.dropTouch();
    closeAll();
    // Destroying the last activity shows the launcher again. A synchronous
    // start skips Launches, which normally brings the new task to the front.
    leaveLauncher();
    ArtWidgets.restarted(vm);
  }

  /** Resolve a link before destroying the stack, so a bad URL leaves the app running. */
  String restartFresh(String url) {
    if (url != null && !url.isBlank()) return AdbShell.view(this, url.trim(), true);
    if (launchDescriptor == null) return "error: no launcher activity";
    clearForRestart();
    launch(launchDescriptor, launchFlags);
    return "ok";
  }

  /** A turn of the main loop: what is due now, and a frame when the display is ready for one. */
  void turn() { turn(false); }
  /** A turn that ends with everything drawn, for a command whose answer has to include its effect. */
  void tick() { turn(true); }

  boolean awaitsTraversal() {
    if (inFrame || !dirty || stack.isEmpty()) return false;
    for (Win w : windows.shown()) if (!w.removed && (w.first || w.layoutRequested || w.insetsDirty)) return true;
    return false;
  }

  /** Tests on the UI thread cannot leave a first traversal to the blocked main loop.
   * Give it one display opportunity without drawing twice per vsync or draining animations.
   * A simulated clock only advances when its driver asks it to. */
  void idleTurn(boolean sharedThread) {
    if (inFrame) return;
    int before = frames;
    turn();
    if (inFrame || clock != wallClock || before != frames || !dirty || stack.isEmpty()) return;
    long left;
    if (skipsIdle) skip(nextFrameNs - nowNanos());
    while ((left = nextFrameNs - nowNanos()) > 0) {
      if (Thread.currentThread().isInterrupted()) return;
      Pacing.park(Pacing.step(left));
    }
    turn();
  }

  private void turn(boolean drawNow) {
    if (inFrame) return;
    AppRestarts.check(vm);
    long nowNs = nowNanos(), began = System.nanoTime();
    int before = frames;
    long frameNs = frameNanos();
    if (held && (lastFrameNs == Long.MIN_VALUE || nowNs >= lastFrameNs + frameNs)) dirty = true;
    if (posted.getAndSet(false)) dirty = true;
    // Bound a turn so a runnable that reposts itself cannot starve control.
    // Layout and drawing belong to the frame whose callbacks have just run.
    frameCallbacks.ran = false;
    for (int i = 0; i < 64 && !finished() && !(frameCallbacks.ran && dirty); i++) {
      if (modalAttached) {
        modalAttached = false;
        windows.refocus();
      } else if (!pending.isEmpty()) Launches.run(this, pending.remove());
      else if (!stack.isEmpty() && stack.element().recreate && !behind.away) recreate(stack.element()); // also one that has finished since
      else if (!closing.isEmpty()) destroy(closing.remove());
      else if (!loopers.dispatchNanos(nowNanos(), frames == 0 && dirty && !stack.isEmpty())) break;
      AppRestarts.check(vm);
    }
    behind.cover();
    nowNs = nowNanos();
    if (!finished()) dirty |= animators.animateNanos(nowNs);
    // Callbacks have their own vsync: nextFrameNs is past it when the last draw came late.
    if (dirty && (!stack.isEmpty() || launcher.isShown()) && (drawNow || frameCallbacks.ran || frameDue(nowNs))) {
      frames++;
      dirty = false;
      held = false;
      lastFrameNs = nowNs;
      nextFrameNs = nextVsync(nowNs);
      inFrame = true;
      boolean trace = ArtTracer.enabled;
      if (trace) {
        ArtTracer.beginSection("apksim", "Host.render");
        ArtTracer.beginSection("apksim", "HwRenderer.draw");
      }
      try { if (!launcher.isShown()) windows.frame(); }
      finally {
        inFrame = false;
        if (trace) {
          ArtTracer.endSection("apksim");
          ArtTracer.endSection("apksim");
          ArtTracer.counter("apksim", "apksim.frames", frames);
        }
      }
      Screen top = stack.peek();
      if (top != null && top.processId != 0 && top.remote == null && top.started) vm.processes.event(top, false);
      TestMovies movies = vm.movies;
      if (movies != null) movies.capture(windows);
      if (ArtRecorder.screenOn && vm.recorder != null) vm.recorder.onFrame(this);
    }
    pace.turn(began, System.nanoTime(), before != frames);
    AppRestarts.check(vm);
  }

  LongSupplier clock = wallClock;
  boolean usesWallClock() { return clock == wallClock; }
  long now() { return clock.getAsLong(); }
  private long wallNanos() { return System.nanoTime() + skippedNs.get(); }
  long nowNanos() { return clock == wallClock ? wallNanos() : clock.getAsLong() * 1_000_000L; }

  boolean skipped() { return skippedNs.get() != 0; }

  void skip(long ns) {
    if (ns <= 0) return;
    skippedNs.addAndGet(ns);
    loopers.clockMoved();
  }

  /** SystemClock.sleep. The test's thread skips from one thing due to the next, so all of them run at their time;
   * the main thread, which nothing can run on meanwhile, skips it all. Any other thread waits for the time to come.
   * So does UiAutomator between two looks at the screen: it waits for the app, whose workers need real time. */
  void sleep(long ms) throws InterruptedException {
    if (!skipsIdle || clock != wallClock) { Thread.sleep(ms); return; }
    long end = nowNanos() + Math.min(ms, Long.MAX_VALUE / 4_000_000L) * 1_000_000L;
    if (vm.threads.isMain()) skip(end - nowNanos());
    else if (InstrumentationApi.isTester(vm) && !polls()) {
      boolean interrupted = Thread.interrupted(); // which ends no SystemClock.sleep
      try { while (nowNanos() < end) {
        Object moved = InstrumentationApi.main(vm, () -> {
          boolean held = loopers.held();
          if (!held && !finished()) turn();
          long left = end - nowNanos(), next = held ? left : Math.min(left, Math.min(nextDelayNanos(), loopers.othersDelayNanos(nowNanos())));
          skip(next);
          return next > 0;
        }, end - nowNanos());
        if (moved == null) return; // The main thread was busy all the time, perhaps with waiting for this one.
        if (!(boolean) moved) java.util.concurrent.locks.LockSupport.parkNanos(100_000L);
        interrupted |= Thread.interrupted();
      } } finally { if (interrupted) Thread.currentThread().interrupt(); }
    } else loopers.sleepUntil(end);
  }
  private boolean polls() {
    for (StackTraceElement at : vm.stack.trace(Thread.currentThread())) {
      String type = at.getClassName();
      if (!type.startsWith("androidx.test.uiautomator.")) continue;
      type = type.substring(26);
      if (type.equals("WaitMixin") || type.equals("UiObject") && at.getMethodName().startsWith("wait")
          || type.equals("UiObject") && at.getMethodName().equals("findAccessibilityNodeInfo")) return true;
    }
    return false;
  }

  static View view(Object peer) { return (View) ((Obj) peer).data; }
  static int bit(boolean value) { return value ? 1 : 0; }
  static String text(Object value) { return Objects.toString(Vm.ref(value), ""); }

  Obj event(int code, int action) {
    return Keys.make(vm, action, code, 0).peer;
  }

  String stackTrace(Object value) {
    if (value == null) return "";
    Object thrown = value;
    if (value instanceof Obj obj && obj.data instanceof Throwable) value = obj.data;
    if (!(value instanceof Throwable error)) return value.toString();
    // Log suppresses the entire trace for a failed DNS lookup, even through a wrapper.
    var seen = new java.util.IdentityHashMap<Throwable, Boolean>();
    for (Throwable t = error; t != null && seen.put(t, true) == null; t = t.getCause())
      if (t instanceof java.net.UnknownHostException) return "";
    var out = new StringWriter();
    vm.stack.print(vm, thrown, new PrintWriter(out));
    return out.toString();
  }

  /** Calls of the platform that nothing here implements. */
  final ArtGaps gaps;

  Object invoke(String owner, MethodKey called, Object receiver, Object[] a) {
    try {
      return inScope(owner, called, receiver, a);
    } catch (UnsupportedOperationException e) {
      Obj self = receiver instanceof Obj guest ? guest : null;
      if (!gaps.covers(e, owner, called, self)) throw vm.bridge.passed(e);
      return gaps.answer(owner, called, self);
    } catch (Throwable t) {
      throw vm.bridge.passed(t);
    }
  }

  private Object inScope(String owner, MethodKey called, Object receiver, Object[] a) {
    Resources.Scope scope = vm.resources.scoped && receiver instanceof Obj self ? Contexts.scope(vm, self, called.name) : null;
    if (scope == null && !(vm.resources.scoped && receiver instanceof Obj self && vm.resources.entered() && Contexts.host(vm, self, called.name)))
      return answer(owner, called, receiver, a);
    Resources.Entered before = scope == null ? vm.resources.enterOwn() : vm.resources.enter(scope);
    try {
      Object result = answer(owner, called, receiver, a);
      if (result instanceof Obj made && (made.type.equals(Themes.ARRAY) || made.type.equals(Themes.THEME) && Contexts.owns((Obj) receiver, called.name, made)))
        Contexts.keep(made, scope);
      return result;
    } finally {
      vm.resources.leave(before);
    }
  }

  /** The configuration changed with the app running: told to whoever handles it, and the rest is made again. */
  void configurationChanged(int mask) {
    if (mask == 0) return;
    loopers.postMain(() -> {
      Obj config = Configs.of(vm).shared();
      List<Object> told = new ArrayList<>(List.of(app));
      told.addAll(componentCallbacks);
      told.addAll(Services.of(vm).all());
      told.addAll(Providers.of(vm).all());
      for (Object to : told) // each its own copy: an app may write in it, and the activities get theirs after
        vm.call(to, "onConfigurationChanged", "(" + Configs.CONFIG + ")V", vm.construct(Configs.CONFIG, "(" + Configs.CONFIG + ")V", config));
      for (Screen screen : new ArrayList<>(stack)) {
        if (screen.finishing || screen.remote != null) continue;
        int handled = screen.info == null ? 0 : screen.info.configChanges();
        if ((mask & ~handled) == 0) vm.call(screen.activity, "onConfigurationChanged", "(" + Configs.CONFIG + ")V", config);
        else screen.recreate = true;
        // Every window's views hear of it, a dialog's as well as the activity's.
        if (!screen.recreate) for (Win win : windows.of(screen)) win.root.vConfigured(config);
      }
      dirty = true;
      vm.wakeMain();
    });
  }

  private Object answer(String owner, MethodKey called, Object receiver, Object[] a) {
    // The key's own strings have their hash codes, which every switch below asks for.
    String name = called.name, descriptor = called.descriptor, method = called.text();
    Obj self = (Obj) receiver;
    if (owner.equals(NativeActivity.TYPE)) {
      if (name.equals("<init>")) return null;
      if (self != null && self.data instanceof Screen screen && name.startsWith("on"))
        NativeActivity.dispatch(screen, method, a);
      owner = ACTIVITY;
    }
    Object hosted = Hosts.invoke(vm, owner, self, called, a);
    if (hosted != Hosts.NONE) return hosted;
    Object known = Platform.invoke(vm, owner, method, self, a);
    if (known != Platform.MISSING) return known;
    if (owner.equals("Landroid/opengl/GLException;") && method.equals("<init>(ILjava/lang/String;)V")) {
      self.data = new RuntimeException((String) a[1]);
      return null;
    }
    if (owner.equals(BASE_STATE) || owner.equals(ABS_STATE)) {
      switch (method) {
        case "<init>(Landroid/os/Parcelable;)V" -> {
          self.data = a[0] == context.instance(ABS_STATE) ? null : a[0];
          return null;
        }
        case "getSuperState()Landroid/os/Parcelable;" -> { return self.data; }
      }
    }
    if (owner.equals("Landroid/database/DataSetObserver;") && (method.equals("onChanged()V") || method.equals("onInvalidated()V")))
      return null;
    if (owner.equals("Landroid/view/PointerIcon;")) {
      if (method.equals("getSystemIcon(Landroid/content/Context;I)Landroid/view/PointerIcon;")) {
        Obj icon = vm.allocate(owner);
        icon.data = a[1];
        return icon;
      }
      if (method.equals("getType()I")) return self.data;
    }
    if (self != null && owner.equals(CONTROLLER)) {
      return self.data instanceof Win win ? Win.control(vm, win, method, a) : ((PhoneWindow) self.data).early(method, a);
    }
    if (owner.equals(Gestures.Detector.SIMPLE)) return Gestures.Detector.simple(method);
    if (owner.equals(Gestures.Scale.SIMPLE)) return Gestures.Scale.simple(method);
    if (owner.equals("Landroid/view/Gravity;")) return Measurements.gravity(vm, method, a);
    if (owner.equals(Measurements.SPEC)) return Measurements.spec(method, a);
    if (self == null) {
      switch (method) {
        case "getChildMeasureSpec(III)I" -> { return Measurements.child((int) a[0], (int) a[1], (int) a[2]); }
        case "getDefaultSize(II)I" -> { return ((int) a[1] & Measurements.MASK) == 0 ? a[0] : Measurements.size((int) a[1]); }
        case "combineMeasuredStates(II)I" -> { return (int) a[0] | (int) a[1]; }
        case "resolveSize(II)I", "resolveSizeAndState(III)I" -> {
          int size = Measurements.resolve((int) a[0], (int) a[1]);
          if (a.length == 2) return size;
          int state = (int) a[2] & 0xff000000;
          if (((int) a[1] & Measurements.MASK) == Measurements.LIMIT && size < (int) a[0]) state |= 0x01000000;
          return size | state;
        }
      }
    }
    if (self != null && self.data instanceof Layouts.Attributes attrs) return attrs.invoke(method, a);
    if (self != null && self.data instanceof Layouts.Pull p) return p.call(method, a);
    if (TextLayouts.handles(owner, self)) return TextLayouts.invoke(vm, owner, self, method, a);
    if (SpanTypes.handles(owner)) return SpanTypes.invoke(vm, owner, self, method, a);
    if (Fonts.handles(owner)) {
      Object result = Fonts.call(vm, owner, method, self, a);
      if (result != Platform.MISSING) return result;
    }
    if (Typefaces.handles(owner)) return Typefaces.invoke(vm, owner, self, method, a);
    if (owner.equals("Landroid/content/res/Resources;") && method.equals("getSystem()Landroid/content/res/Resources;"))
      return context.instance(owner);
    if (owner.equals(FrameCallbacks.CHOREOGRAPHER) || owner.equals(FrameCallbacks.DATA) || owner.equals(FrameCallbacks.TIMELINE))
      return frameCallbacks.invoke(vm, self, method, a);
    if (GuestText.handles(owner))
      return GuestText.invoke(vm, owner, self, method, a);
    if (owner.equals(WindowEdges.EDGES) || owner.equals(WindowEdges.BUILDER) || owner.equals(WindowEdges.TYPE)
        || owner.equals(WindowEdges.CUTOUT) || owner.equals(WindowEdges.CORNER) || owner.equals(INSETS)) {
      Object bounds = self == null ? Platform.MISSING : InsetBounds.call(vm, owner, method, self, a);
      return bounds != Platform.MISSING ? bounds : WindowEdges.invoke(vm, owner, self, method, a, ime);
    }
    if (method.equals("getSystemService(Ljava/lang/String;)Ljava/lang/Object;") && "layout_inflater".equals(a[0])) return Layouts.own(vm, self);
    if (method.equals("getLayoutInflater()Landroid/view/LayoutInflater;")
        || method.equals("getSystemService(Ljava/lang/Class;)Ljava/lang/Object;") && a[0] instanceof Vm.Type t
            && t.descriptor().equals(Layouts.INFLATER))
      return Layouts.from(vm, self);
    if (method.equals("getDrawable(I)" + Drawables.BASE)
        && (owner.equals("Landroid/content/res/Resources;") || vm.isInstance(self, "Landroid/content/Context;"))
        || method.equals("getDrawable(ILandroid/content/res/Resources$Theme;)" + Drawables.BASE))
      return Drawables.load(vm, (int) a[0], a.length > 1 ? (Obj) a[1] : owner.equals("Landroid/content/res/Resources;") ? null
          : (Obj) vm.call(self, "getTheme", "()" + Themes.THEME));
    if (owner.equals("Landroid/util/StateSet;") && method.equals("trimStateSet([II)[I")) {
      int[] states = (int[]) a[0];
      int size = (int) a[1];
      return states.length == size ? states : java.util.Arrays.copyOf(states, size);
    }
    if (owner.equals(Colors.LIST)) return Colors.invoke(self, method, a);
    if (method.equals("getColorStateList(I)" + Colors.LIST) && !owner.equals(Themes.ARRAY)
        || method.equals("getColorStateList(ILandroid/content/res/Resources$Theme;)" + Colors.LIST)) {
      Obj theme = a.length > 1 ? (Obj) a[1] : vm.isInstance(self, "Landroid/content/Context;")
          ? (Obj) vm.call(self, "getTheme", "()" + Themes.THEME) : null;
      return Colors.load(vm, (int) a[0], theme);
    }
    if (self != null && self.data instanceof GuestSurface surface) return surface.invoke(self, method, a);
    if (self != null && self.data instanceof GuestSurface.Holder holder) return holder.invoke(self, method, a);
    if (Themes.handles(owner, method)) return Themes.invoke(vm, owner, method, self, a);
    if (vm.resources.handles(owner, method, self, a)) {
      Resources source = self != null && self.data instanceof Resources other ? other : vm.resources;
      return source.lookup(self, method, a);
    }
    if (owner.equals(Outlines.TYPE)) return Outlines.call(vm, self, method, a);
    if (owner.startsWith("Landroid/graphics/") && !method.startsWith("rgb(") && !method.startsWith("argb("))
      throw new UnsupportedOperationException(owner + "." + method);
    if (method.equals("registerComponentCallbacks(Landroid/content/ComponentCallbacks;)V")
        || method.equals("unregisterComponentCallbacks(Landroid/content/ComponentCallbacks;)V")) {
      if (method.startsWith("register")) componentCallbacks.add(a[0]);
      else componentCallbacks.remove(a[0]);
      return null;
    }
    if (method.equals("registerActivityLifecycleCallbacks(Landroid/app/Application$ActivityLifecycleCallbacks;)V")
        || method.equals("unregisterActivityLifecycleCallbacks(Landroid/app/Application$ActivityLifecycleCallbacks;)V")) {
      List<Object> list = self == app ? applicationCallbacks : ((Screen) self.data).lifecycle.callbacks;
      if (name.startsWith("register")) list.add(a[0]);
      else list.removeIf(callback -> callback == a[0]);
      return null;
    }
    if (name.equals("<init>")) {
      switch (owner) {
        case "Landroid/view/WindowInsetsAnimation$Callback;" -> { self.data = a[0]; return null; }
        case "Landroid/view/inputmethod/CursorAnchorInfo$Builder;",
             "Landroid/view/accessibility/AccessibilityNodeProvider;", "Landroid/view/autofill/AutofillManager$AutofillCallback;",
             "Landroid/view/View$AccessibilityDelegate;", "Landroid/database/DataSetObserver;",
             ACTIVITY, APPLICATION, "Landroid/view/animation/Animation;", "Landroid/widget/ArrayAdapter;" -> { return null; }
      }
    }
    if (owner.equals("Landroid/util/Log;") && method.equals("isLoggable(Ljava/lang/String;I)Z"))
      return bit(ArtProps.of(vm).isLoggable((String) Interpreter.identity(a[0]), (int) a[1], 4));
    if (owner.equals("Landroid/util/Log;") && method.equals("getStackTraceString(Ljava/lang/Throwable;)Ljava/lang/String;"))
      return stackTrace(a[0]);
    if (owner.equals("Landroid/util/Log;") && (name.matches("[vdiwe]") || name.equals("wtf") || name.equals("println")) && a.length >= 2) {
      String level;
      String tag;
      String msg;
      String st = null;
      if (name.equals("println") && a.length >= 3) {
        int p = (int) a[0];
        level = p <= 2 ? "V" : p == 3 ? "D" : p == 4 ? "I" : p == 5 ? "W" : p == 6 ? "E" : "F";
        tag = String.valueOf(a[1]);
        msg = String.valueOf(a[2]);
      } else {
        boolean hasMsg = descriptor.startsWith("(Ljava/lang/String;Ljava/lang/String;");
        boolean hasThrow = descriptor.endsWith("Ljava/lang/Throwable;)I");
        level = name.equals("wtf") ? "F" : name.toUpperCase(Locale.ROOT);
        tag = String.valueOf(a[0]);
        msg = hasMsg ? String.valueOf(a[1]) : "";
        st = hasThrow ? stackTrace(a[a.length - 1]) : null;
      }
      GuestLog.of(vm).add(level.charAt(0), tag, st != null ? (msg.isEmpty() ? st : msg + "\n" + st) : msg, vm.threads.tid());
      if (vm.bundles != null) vm.bundles.log(level, tag, msg, st);
      if (ArtRecorder.logcatOn && vm.recorder != null) vm.recorder.recordLog(level, tag, msg, st);
      if (logs) {
        System.err.println(level + "/" + tag + ": " + msg);
        if (st != null) System.err.print(st);
      }
      return 0;
    }
    if (self != null && self.data instanceof View) {
      switch (method) {
        case "postOnAnimation(Ljava/lang/Runnable;)V" -> { return loopers.postAtNanos(self, a[0], nowNanos() + frameNanos(), true); }
        case "post(Ljava/lang/Runnable;)Z", "postDelayed(Ljava/lang/Runnable;J)Z" -> {
          long delay = a.length == 1 ? 0 : Math.max(0, (long) a[1]);
          return loopers.post(self, Vm.ref(a[0]), delay);
        }
        case "removeCallbacks(Ljava/lang/Runnable;)V", "removeCallbacks(Ljava/lang/Runnable;)Z" -> {
          loopers.remove(self, a[0]);
          return 1;
        }
      }
    }
    if (self != null && self.data instanceof Screen screen) return screen.invoke(owner, name, descriptor, self, a);
    switch (owner) {
      case APPLICATION -> {
        switch (method) {
          // The engine itself tells the callbacks registered with a context, after the application.
          case "onCreate()V", "onTerminate()V", "onLowMemory()V", "onTrimMemory(I)V", "onConfigurationChanged(" + Configs.CONFIG + ")V" -> { return null; }
          default -> {}
        }
      }
      case "Landroid/graphics/Color;" -> {
        if (method.equals("rgb(III)I")) return 0xff000000 | (int) a[0] << 16 | (int) a[1] << 8 | (int) a[2];
        if (method.equals("argb(IIII)I")) return (int) a[0] << 24 | (int) a[1] << 16 | (int) a[2] << 8 | (int) a[3];
      }
      case Loopers.MESSAGE, Loopers.LOOPER, Loopers.QUEUE, Loopers.THREAD, Loopers.HANDLER -> { return loopers.invoke(owner, self, method, a); }
      case "Landroid/view/animation/AnimationUtils;" -> {
        if (method.equals("currentAnimationTimeMillis()J")) return now();
      }
      case "Landroid/os/SystemClock;" -> {
        if (method.equals("sleep(J)V")) {
          try {
            sleep(Math.max(0, (long) a[0]));
          } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
          }
          return null;
        }
        if (method.equals("uptimeMillis()J") || method.equals("elapsedRealtime()J")) return now();
        if (method.equals("elapsedRealtimeNanos()J") || method.equals("uptimeNanos()J")) return nowNanos();
        if (method.equals("currentThreadTimeMillis()J"))
          return ArmLooper.clock(3) / 1_000_000L;
      }
    }
    return context(owner, method, self, a);
  }

  static UnsupportedOperationException unsupported(String owner, String method) {
    return new UnsupportedOperationException(owner + "." + method);
  }

  Object context(String owner, String method, Obj self, Object[] a) {
    switch (method) {
      case "getApplicationContext()Landroid/content/Context;", "getApplication()Landroid/app/Application;" -> { return app; }
    }
    return context.invoke(owner, method, self, a);
  }

  String command(String line) throws IOException { return commands.command(line); }

  String nodes() {
    if (launcher.isShown()) return launcher.nodes();
    Screen top = stack.peek();
    if (top != null && top.remote != null && !top.remoteEnded) return vm.processes.control(top, "nodes", "nodes");
    return finished() ? "" : windows.nodes();
  }

}
