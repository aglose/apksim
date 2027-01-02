package dev.apksim.art;

import dev.apksim.ArtManifest.Info;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/**
 * Starting activities: which of the app's activities takes an intent, and which screen of the stack is reused.
 * PeerApps checks other installed APKs under apksim os. Files and photos are
 * chosen in {@link Pickers}, what is shared goes to the log, and the other screens that every phone has (Settings)
 * open a notice that says this device has none.
 */
final class Launches {
  static final int NEW_TASK = 0x10000000;
  static final int SINGLE_TOP = 0x20000000, MULTIPLE_TASK = 0x08000000, CLEAR_TOP = 0x04000000, REORDER = 0x00020000;
  private static final int NEW_DOCUMENT = 0x00080000;
  static final int FORWARD = 0x02000000;  // FORWARD_RESULT
  private static final int CLEAR_TASK = 0x00008000, NO_HISTORY = 0x40000000, NO_USER_ACTION = 0x00040000;

  private Launches() {}

  /** Checks the intent now, as startActivity does, and starts it on the next turn of the main queue. */
  static void start(Vm vm, Obj caller, Obj peer, int request) {
    start(vm, caller, peer, request, false);
  }

  /** FOLLOWS: it comes after another one of the same startActivities, which asks for it, and needs no NEW_TASK. */
  private static void start(Vm vm, Obj caller, Obj peer, int request, boolean follows) {
    if (peer == null) throw new Vm.Thrown(new NullPointerException("intent"));
    Obj intent = Intents.copy(peer);
    Screen asks = screen(caller), from = asks == null ? null : asks.now();
    if (caller != null && vm.instrumentation != null && vm.instrumentation.intercept(vm, from, intent, request)) return;
    // A chooser with one app to choose from goes to it.
    Obj inner = Intents.of(intent).component == null ? chosen(Intents.of(intent)) : null;
    boolean picks = inner != null && SystemApps.activity(vm, Intents.of(inner)) != null && !Pickers.denied(vm, Intents.of(inner));
    if (picks) intent = Intents.copy(inner);
    Intents i = Intents.of(intent);
    if (picks || AccessPrompts.permission(vm, i) != null || system(i)) { // to the picker also where the app could be chosen itself
      queue(vm, intent, null, request, from);
      return;
    }
    var found = Packages.resolve(vm, intent, Kind.ACTIVITY, i.component == null ? 0x10000 : 0);
    if (found.isEmpty() && vm.framework.peers != null && vm.framework.peers.start(intent, from, request, caller != null)) return;
    if (found.isEmpty() && from != null && request >= 0 && vm.framework.plugins != null
        && !vm.framework.context.pkg.equals(i.component == null ? i.packageName : i.component.pkg())) {
      Framework.Result result = vm.framework.plugins.activity(intent, request);
      if (result != null) {
        vm.framework.postAnswer(from, result);
        return;
      }
    }
    if (found.isEmpty() && vm.framework.guestPlugins != null
        && !vm.framework.context.pkg.equals(i.component == null ? i.packageName : i.component.pkg())) {
      // With FLAG_ACTIVITY_FORWARD_RESULT the answer goes to the activity that started FROM for a result, which FROM then owes nothing.
      boolean forward = (i.flags & FORWARD) != 0 && request < 0 && from != null && from.request >= 0 && from.caller != null;
      if (vm.framework.guestPlugins.activity(forward ? from.caller : from, intent, forward ? from.request : request)) {
        if (forward) from.request = -1;
        return;
      }
    }
    if (found.isEmpty() && shared(vm, i)) { // a chooser tells nobody what became of it
      if (from != null && request >= 0) vm.framework.postAnswer(from, new Framework.Result(request, 0, null));
      return;
    }
    if (found.isEmpty() && Camera.capture(vm, i) && Pickers.denied(vm, i))
      throw new Vm.Thrown(new SecurityException("Permission Denial: starting " + i + " with revoked permission " + Pickers.CAMERA));
    if (found.isEmpty() && (page(i) || SystemApps.activity(vm, i) != null)) { // every phone has a browser: the app goes on, and the prompt says that there is none here
      queue(vm, intent, null, request, from);
      return;
    }
    if (found.isEmpty()) throw Platform.error(vm, "Landroid/content/ActivityNotFoundException;", i.component != null
        ? "Unable to find explicit activity class " + i.component.shortString() + "; have you declared this activity in your AndroidManifest.xml, or does your intent not match its declared <intent-filter>?"
        : "No Activity found to handle " + i);
    if (from == null && (i.flags & NEW_TASK) == 0 && caller != null && !follows && (vm.framework.manifest == null || vm.framework.manifest.targetSdk() >= 28))
      throw Platform.error(vm, "Landroid/util/AndroidRuntimeException;", "Calling startActivity() from outside of an Activity context requires the "
          + "FLAG_ACTIVITY_NEW_TASK flag. Is this really what you want?");
    if (i.component == null) i.component = new Component(vm.framework.context.pkg, found.get(0).info().name());
    if (vm.processes != null && vm.processes.isOther()) {
      vm.processes.startActivityInHub(intent, from, request);
      return;
    }
    queue(vm, intent, found.get(0).info(), request, from);
  }

  /** Whether INTENT is for SCREEN's own class and makes no new task: startActivityIfNeeded then starts nothing (ActivityStarter.recycleTask). */
  static boolean itself(Vm vm, Screen screen, Obj intent) {
    if (intent == null) return false;
    Intents i = Intents.of(intent);
    if ((i.flags & 0x80000) != 0 || (i.flags & 0x18000000) == 0x18000000) return false; // NEW_DOCUMENT, NEW_TASK | MULTIPLE_TASK
    var found = Packages.resolve(vm, intent, Kind.ACTIVITY, i.component == null ? 0x10000 : 0);
    if (found.isEmpty() || vm.framework.manifest == null) return false;
    Info info = found.get(0).info();
    return vm.framework.manifest.activityTarget(info.name()).equals(screen.now().activity.type);
  }

  /**
   * Activity.navigateUpTo: FROM and those below it end, down to the one that ASKED names, as it was started (an alias by its
   * own name). ASKED is then started for that one ({@link AppTask.Up}). False when it is not below: then only FROM ends.
   */
  static boolean up(Vm vm, Screen from, Obj asked) {
    Obj intent = Intents.copy(asked);
    if (vm.threads.isMain()) return goesUp(vm, from, intent);
    var answer = new java.util.concurrent.CompletableFuture<Boolean>();
    vm.framework.loopers.postMain(() -> {
      try { answer.complete(goesUp(vm, from, intent)); }
      catch (Throwable e) { answer.completeExceptionally(e); }
    });
    try { return answer.join(); }
    catch (java.util.concurrent.CompletionException e) { throw e.getCause() instanceof RuntimeException r ? r : e; }
  }

  private static boolean goesUp(Vm vm, Screen caller, Obj intent) {
    Intents i = Intents.of(intent);
    var found = Packages.resolve(vm, intent, Kind.ACTIVITY, 0);
    if (i.component == null) {
      if (found.isEmpty()) return false;
      i.component = new Component(vm.framework.context.pkg, found.get(0).info().name());
    }
    Screen from = caller.ending();
    // The default process knows the whole task.
    boolean other = vm.processes != null && vm.processes.isOther();
    boolean parent = !found.isEmpty() && (other ? vm.processes.upInHub(intent, from) : up(vm, from, intent, found.get(0).info()));
    from.finish();
    return parent;
  }

  /** The same in the process that has the task, where FROM may stand for another one's: it ends here only if there is such a parent. */
  static boolean up(Vm vm, Screen from, Obj intent, Info info) {
    Framework fw = vm.framework;
    Component asked = Intents.of(intent).component;
    List<Screen> between = new ArrayList<>();
    Screen parent = null;
    boolean below = false;
    for (Screen s : fw.stackOf(from)) {  // top first
      if (s.border != from.border || !below && s != from) continue;
      if (below && !s.finishing && asked.pkg().equals(fw.context.pkg) && asked.name().equals(s.info == null ? s.name() : s.info.name())) {
        parent = s;
        break;
      }
      if (below) between.add(s);
      below = true;
    }
    if (parent == null) return false;
    from.finish();
    for (Screen s : between) Activities.cancel(s);
    queue(vm, intent, info, -1, from, new AppTask.Up(fw, parent, info, Intents.of(intent).flags));
    return true;
  }

  /** The start of {@link #up}, for the screen of NAME. ALL: with NEW_TASK and CLEAR_TASK, nothing of the task stays. */
  private static void goUp(Framework fw, Framework.Start start, String name, boolean all) {
    AppTask.Up up = start.up();
    List<Screen> over = new ArrayList<>(), gone = new ArrayList<>();
    Screen target = null, top = fw.stack.peek();
    for (Screen s : fw.stack) {  // top first; what a device has in another task is passed by
      if (s.border != up.parent.border) continue;
      if (s.finishing) {  // the one that asked and those between, whose results come first
        gone.add(s);
        continue;
      }
      if (!all && s.name().equals(name)) {
        target = s;
        break;
      }
      over.add(s);
    }
    boolean takes = up.takes && target != null && (up.clears || up.stays || over.isEmpty());
    if (all) {
      gone.addAll(over);
    } else if (up.clears && target != null) {
      gone.addAll(over);
      if (!takes) gone.add(target);
    }
    for (Screen s : gone) end(s);
    if (!takes) {
      boolean ends = !all && !up.parent.finishing;
      if (ends) end(up.parent);  // before the new one is made, which is the task's root then (isTaskRoot)
      fw.start(start, null, null, null);
      if ((Intents.of(start.intent()).flags & NO_HISTORY) != 0 && fw.stack.peek() != null) fw.stack.element().noHistory = true;
      for (Screen s : gone) fw.destroy(s);
      if (ends) fw.closing.add(up.parent);
      return;
    }
    fw.pause(top);
    fw.toFront(target);
    renew(fw, target, start, gone);
    if (top != target && !gone.contains(top)) fw.stop(top);
  }

  private static void queue(Vm vm, Obj intent, Info info, int request, Screen from) {
    queue(vm, intent, info, request, from, null);
  }

  private static void queue(Vm vm, Obj intent, Info info, int request, Screen from, AppTask.Up up) {
    AppTask.Turn[] last = AppTask.SEVERAL.get();
    if (last != null) last[0] = new AppTask.Turn(last[0]);
    vm.framework.pending.add(new Framework.Start(intent, info, request, from, 0, AppTask.asked(vm.framework, from, Intents.of(intent).flags), last == null ? null : last[0], up));
    vm.wakeMain();
  }

  /** Starts that no activity asks for. A device adds NEW_TASK to the first of them. */
  static void background(Vm vm, Obj[] intents) {
    Intents.of(intents[0]).flags |= NEW_TASK;
    several(vm, null, intents);
  }

  /** INTENTS in one go: CALLER asks for the first, and each of the others is asked for by the one before it. */
  static void several(Vm vm, Obj caller, Object[] intents) {
    AppTask.several(() -> { for (int i = 0; i < intents.length; i++) start(vm, caller, (Obj) intents[i], -1, i > 0); });
  }

  static Screen screen(Obj context) {
    Object at = context;
    while (at instanceof Obj o) {
      if (o.data instanceof Screen s) return s;
      if (o.data instanceof Dialogs d) return d.window.screen;
      at = o.data;
    }
    return null;
  }

  /** What a chooser is to choose an app for. */
  private static Obj chosen(Intents i) {
    return "android.intent.action.CHOOSER".equals(i.action) && i.extras != null
        && Vm.ref(Extras.values(Extras.peer(i.extras)).get("android.intent.extra.INTENT")) instanceof Obj o && o.data instanceof Intents ? o : null;
  }

  /** A share sheet, or a share to whichever app takes it: the log has what was shared, as there is no app to give it to. */
  private static boolean shared(Vm vm, Intents i) {
    if (i.component != null || i.packageName != null || i.action == null) return false;
    boolean chooser = i.action.equals("android.intent.action.CHOOSER");
    Obj inner = chosen(i);
    Intents what = !chooser ? i : inner == null ? null : Intents.of(inner);
    if (what == null || !"android.intent.action.SEND".equals(what.action) && !"android.intent.action.SEND_MULTIPLE".equals(what.action)) {
      if (chooser) System.err.println("[apksim] art: no app to choose from for " + what);
      return chooser;
    }
    java.util.Map<String, Object> extras = what.extras == null ? java.util.Map.of() : Extras.values(Extras.peer(what.extras));
    java.util.StringJoiner said = new java.util.StringJoiner(" ");
    for (String name : List.of("SUBJECT", "TEXT")) if (extras.get("android.intent.extra." + name) != null) said.add(vm.text(extras.get("android.intent.extra." + name)).replace('\n', ' '));
    if (extras.get("android.intent.extra.STREAM") != null) said.add(vm.text(extras.get("android.intent.extra.STREAM")));
    System.err.println("[apksim] shared: " + said);
    return true;
  }

  /** Whether a tab of `apksim serve` was told of this web link, with the sign-in's way back to the app where it has one. */
  private static boolean handedOver(Vm vm, Intents i) {
    if (i.data == null || !page(i)) return false;
    String url = i.data.toString();
    int colon = url.indexOf(':');
    return dev.apksim.HostLinks.handOver(url.substring(0, colon).toLowerCase(java.util.Locale.ROOT) + url.substring(colon), wayBack(vm, i.data));
  }

  /** The link's `redirect_uri` (or `redirect_url`) when one of the app's own browsable filters takes it, else null. */
  private static String wayBack(Vm vm, GuestUri link) {
    for (String key : List.of("redirect_uri", "redirect_url")) {
      String value = link.parameter(key);
      if (value == null || value.isEmpty()) continue;
      GuestUri back = new GuestUri(value);
      if (back.scheme() == null || back.scheme().equalsIgnoreCase("http") || back.scheme().equalsIgnoreCase("https") && back.host() == null) return null;
      Obj probe = Intents.link(back);
      Intents.of(probe).categories = new java.util.LinkedHashSet<>(List.of("android.intent.category.BROWSABLE"));
      return Packages.resolve(vm, probe, Kind.ACTIVITY, 0).isEmpty() ? null : value;
    }
    return null;
  }

  private static boolean page(Intents i) {
    if (i.component == null && i.packageName == null && "android.provider.action.QUICK_CONTACT".equals(i.action)) return true; // and a contacts app
    return i.component == null && i.packageName == null && "android.intent.action.VIEW".equals(i.action) && i.data != null
        && ("https".equals(i.data.scheme()) || "http".equals(i.data.scheme()));
  }

  /** Actions a phone's own system apps answer. */
  static boolean system(Intents i) {
    if (i.component != null || i.action == null) return false;
    if (i.action.equals("android.app.action.CONFIRM_DEVICE_CREDENTIAL"))
      return i.packageName == null || i.packageName.equals("com.android.settings");
    if (i.packageName != null) return false;
    if (i.action.startsWith("android.settings.")) return true;
    return switch (i.action) {
      case "android.intent.action.RINGTONE_PICKER", "android.app.role.action.REQUEST_ROLE" -> true;
      default -> false;
    };
  }

  /** Whether what {@link #apart} says of it is for a document, as AppTasks.document. */
  static boolean document(Info declared, int flags) {
    int document = declared == null ? 0 : declared.number("documentLaunchMode", 0);
    return (flags & NEW_DOCUMENT) != 0 || document == 1 || document == 2;
  }

  /** As AppTasks.apart: whether a start with FLAGS has a task or a document of its own. "never", 3, takes no notice of them, nor do singleTask and singleInstance. */
  static boolean apart(Info declared, int flags) {
    int mode = declared == null ? 0 : declared.launchMode(), document = declared == null ? 0 : declared.number("documentLaunchMode", 0);
    return document != 3 && mode != 2 && mode != 3
        && (document == 1 || document == 2 || (flags & NEW_DOCUMENT) != 0 || (flags & (NEW_TASK | MULTIPLE_TASK)) == (NEW_TASK | MULTIPLE_TASK));
  }

  private static Screen find(Framework fw, String name) {
    for (Screen s : fw.stack) if (!s.finishing && s.name().equals(name)) return s;
    return null;
  }

  static boolean ofTest(Framework fw, String name) {
    return fw.vm.instrumentation != null && fw.manifest != null && fw.manifest.component(Kind.ACTIVITY, name) == null
        && fw.vm.instrumentation.manifest.component(Kind.ACTIVITY, name) != null;
  }

  /** Finish everything above a screen that comes back to the front. Nothing of it is shown in between. */
  private static List<Screen> above(Framework fw, Screen target) {
    List<Screen> gone = new ArrayList<>();
    for (Screen s : fw.stack) {
      if (s == target) break;
      end(s);
      gone.add(s);
    }
    return gone;
  }

  /** It goes for a start, and does not send a result that it has set. */
  static void end(Screen s) {
    if (!s.finishing) {
      s.result = 0;
      s.resultData = null;
    }
    s.finishing = true;
  }

  /** On the main thread, outside any guest call. */
  static void run(Framework fw, Framework.Start start) {
    if (fw.behind.locked) { // the app itself does not unlock the phone (Behind.open)
      place(fw, start);
      fw.behind.cover();
      return;
    }
    // Its task comes to the front: as it was for a prompt, which is a window of the activity there.
    if (start.info() == null) fw.behind.back();
    fw.behind.back(() -> place(fw, start));
  }

  private static void place(Framework fw, Framework.Start start) {
    Vm vm = fw.vm;
    Intents i = Intents.of(start.intent());
    String access = AccessPrompts.permission(vm, i);
    boolean picks = start.info() == null && access == null && SystemApps.activity(vm, i) != null;
    if (start.info() == null && access == null && !picks && handedOver(vm, i)) return; // the app goes on, as beside a browser's window, and so does the launcher
    if (fw.behind.away && !fw.behind.locked) { // it has no activity yet, and the launcher was all there is
      fw.launcher.leave();
      fw.behind.away = false;
    }
    if (access != null) { fw.prompts.leave(start, screen -> fw.prompts.specialAccess(screen, access, start.request())); return; }
    if (picks) { Pickers.of(vm).ask(start); return; }
    if (start.info() == null) { fw.prompts.leave(start, screen -> fw.prompts.absent(screen, i.action, start.request())); return; }
    fw.behind.home = false;
    Info info = start.info();
    Info declared = info.target() == null ? info : fw.manifest.component(Kind.ACTIVITY, info.target());
    String name = declared == null ? info.target() : declared.name();
    int mode = declared == null ? 0 : declared.launchMode(), flags = i.flags;
    Screen top = fw.stack.peek();
    int document = declared == null ? 0 : declared.number("documentLaunchMode", 0);  // intoExisting and always are starts, as AppTasks.bringsToFront has it
    // A singleTop one on top of the app's task, with the widgets' home screen over it, gets the intent. Not one for a task of its own.
    boolean apart = apart(declared, flags);
    Screen front = apart ? null : ArtWidgets.under(fw);
    if (front != null && start.request() < 0 && start.peerToken() == 0 && (mode == 1 || (flags & SINGLE_TOP) != 0) && (flags & CLEAR_TASK) == 0 && front.name().equals(name)) {
      renew(fw, front, start, above(fw, front));
      return;
    }
    if (document != 1 && document != 2 && start.peerToken() == 0 && ArtWidgets.leavesHome(fw, i, name, mode, start.request())) return;
    if (top != null && (flags & NO_USER_ACTION) == 0 && top.resumed) top.leaving = true;
    if (start.up() != null) {
      goUp(fw, start, name, (flags & CLEAR_TASK) != 0 && (flags & NEW_TASK) != 0);
      return;
    }
    boolean reuse = start.request() < 0 && start.peerToken() == 0 && top != null;
    if (reuse && (flags & CLEAR_TASK) != 0 && (flags & NEW_TASK) != 0) {
      // ActivityScenario's helpers are the test package's, whose task is another: neither start clears the other's.
      boolean test = ofTest(fw, name);
      List<Screen> gone = new ArrayList<>();
      for (Screen s : fw.stack) if (ofTest(fw, s.name()) == test) {
        s.finishing = true;
        gone.add(s);
      }
      fw.start(start, null, null, null);
      for (Screen s : gone) fw.destroy(s);
      if ((flags & NO_HISTORY) != 0 && fw.stack.peek() != null) fw.stack.element().noHistory = true;
      return;
    }
    if (reuse) {
      Screen same = top.name().equals(name) && !top.finishing ? top : null;
      if (same != null && (mode != 0 || (flags & SINGLE_TOP) != 0)) { renew(fw, same, start, List.of()); return; }
      Screen known = mode >= 2 || (flags & (CLEAR_TOP | REORDER)) != 0 ? find(fw, name) : null;
      if (known != null && (flags & CLEAR_TOP) == 0 && mode < 2) { // REORDER_TO_FRONT keeps the others
        fw.pause(top);
        fw.toFront(known);
        renew(fw, known, start, List.of());
        fw.stop(top);
        return;
      }
      if (known != null) {
        if (mode == 0 && (flags & SINGLE_TOP) == 0) { // a standard activity is finished and made again
          List<Screen> gone = above(fw, known);
          end(known);
          gone.add(known);
          fw.start(start, null, null, null);
          for (Screen s : gone) fw.destroy(s);
        } else renew(fw, known, start, above(fw, known));
        return;
      }
    }
    fw.start(start, null, null, null);
    if (top != null && top.noHistory && fw.stack.peek() != top) top.finish();
    if ((flags & FORWARD) != 0 && start.from() != null && fw.stack.peek() != null) {
      Screen now = fw.stack.element();
      now.request = start.from().request;
      now.caller = start.from().caller;
      now.peerToken = start.from().peerToken;
      start.from().peerToken = 0;
      start.from().request = -1;
    }
    if ((flags & NO_HISTORY) != 0 && fw.stack.peek() != null) fw.stack.element().noHistory = true;
  }

  /** The results of those that go, which the one that comes back is to hear: {@link Framework#destroy} comes after its onResume. */
  private static void answers(List<Screen> gone, Framework.Start start) {
    for (Screen s : gone) {
      if (s.request < 0 || s.caller == null) continue;
      if (!s.caller.finishing) s.caller.results.add(new Framework.Result(s.request, s.result, s.resultData));
      s.request = -1;
    }
    if (start.up() != null && start.up().answered) start.up().parent.results.add(new Framework.Result(0, 0, null));
  }

  /** An activity that is already there gets the intent, below onResume. Behind the lock screen it stays stopped and gets it at once (AOSP 16's ActivityRecord.deliverNewIntentLocked). */
  static void renew(Framework fw, Screen screen, Framework.Start start, List<Screen> gone) {
    if (!gone.isEmpty()) fw.pause(fw.stack.element());
    else fw.pause(screen);
    fw.change(s -> s.removeAll(gone));
    boolean back = !fw.behind.away; // also over the lock screen
    if (screen.remote != null) {
      answers(gone, start);
      if (back) fw.deliver(screen);
      fw.vm.processes.screen(screen, "intent", start.intent(), back ? 1 : 0, 0);
      if (back) fw.resume(screen);
      for (Screen s : gone) fw.destroy(s);
      return;
    }
    if (back) fw.restart(screen);
    answers(gone, start);
    if (back) fw.deliver(screen);  // what waited for it comes before the intent
    fw.vm.call(screen.activity, "onNewIntent", "(" + Intents.TYPE + ")V", Intents.arrived(fw.vm, start.intent(), fw.vm.loaders.app()));
    if (back) fw.resume(screen);
    for (Screen s : gone) fw.destroy(s);
    fw.dirty = true;
  }

  /** The Context methods of this subject. */
  static Object context(Vm vm, String method, Obj self, Object[] a) {
    int open = method.indexOf('(');
    switch (method.substring(0, open)) {
      case "startActivity" -> start(vm, self, (Obj) a[0], -1);
      case "startActivities" -> several(vm, self, (Object[]) a[0]);
      case "startIntentSender" -> PendingIntents.of(vm).send((Obj) a[0], 0, (Obj) a[1], null, null, true);
      default -> { return Platform.MISSING; }
    }
    return null;
  }
}
