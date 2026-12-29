package dev.apksim.art;

import dev.apksim.ArtManifest.Info;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/**
 * Starting activities: which of the app's activities takes an intent, and which screen of the stack is reused.
 * Nothing else is installed, so an intent for another app fails as on a phone without that app. The screens every
 * phone has (Settings, the document picker, the share sheet) open a notice that says this device has none.
 */
final class Launches {
  private static final int SINGLE_TOP = 0x20000000, NEW_TASK = 0x10000000, CLEAR_TOP = 0x04000000, FORWARD = 0x02000000;
  private static final int REORDER = 0x00020000, CLEAR_TASK = 0x00008000, NO_HISTORY = 0x40000000, NO_USER_ACTION = 0x00040000;

  private Launches() {}

  /** Checks the intent now, as startActivity does, and starts it on the next turn of the main queue. */
  static void start(Vm vm, Obj caller, Obj peer, int request) {
    if (peer == null) throw new Vm.Thrown(new NullPointerException("intent"));
    Obj intent = Intents.copy(peer);
    Intents i = Intents.of(intent);
    Screen from = screen(caller);
    if (caller != null && vm.instrumentation != null && vm.instrumentation.intercept(vm, from, intent, request)) return;
    if (AccessPrompts.permission(vm, i) != null || system(i)) {
      vm.framework.pending.add(new Framework.Start(intent, null, request, from));
      vm.wakeMain();
      return;
    }
    var found = Packages.resolve(vm, intent, Kind.ACTIVITY, i.component == null ? 0x10000 : 0);
    if (found.isEmpty() && page(i)) { // every phone has a browser: the app goes on, and the prompt says that there is none here
      vm.framework.pending.add(new Framework.Start(intent, null, request, from));
      vm.wakeMain();
      return;
    }
    if (found.isEmpty()) throw Platform.error(vm, "Landroid/content/ActivityNotFoundException;", i.component != null
        ? "Unable to find explicit activity class " + i.component.shortString() + "; have you declared this activity in your AndroidManifest.xml, or does your intent not match its declared <intent-filter>?"
        : "No Activity found to handle " + i);
    if (from == null && (i.flags & NEW_TASK) == 0 && caller != null && (vm.framework.manifest == null || vm.framework.manifest.targetSdk() >= 28))
      throw Platform.error(vm, "Landroid/util/AndroidRuntimeException;", "Calling startActivity() from outside of an Activity context requires the "
          + "FLAG_ACTIVITY_NEW_TASK flag. Is this really what you want?");
    if (i.component == null) i.component = new Component(vm.framework.context.pkg, found.get(0).info().name());
    if (vm.processes != null && vm.processes.isOther()) {
      vm.processes.startActivityInHub(intent);
      return;
    }
    vm.framework.pending.add(new Framework.Start(intent, found.get(0).info(), request, from));
    vm.wakeMain();
  }

  static void background(Vm vm, Obj[] intents) {
    for (Obj intent : intents) {
      Intents.of(intent).flags |= NEW_TASK;
      start(vm, null, intent, -1);
    }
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
      case "android.intent.action.CHOOSER", "android.intent.action.GET_CONTENT", "android.intent.action.OPEN_DOCUMENT",
          "android.intent.action.CREATE_DOCUMENT", "android.intent.action.OPEN_DOCUMENT_TREE", "android.provider.action.PICK_IMAGES",
          "android.intent.action.RINGTONE_PICKER", "android.app.role.action.REQUEST_ROLE" -> true;
      default -> false;
    };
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
      s.finishing = true;
      gone.add(s);
    }
    return gone;
  }

  /** On the main thread, outside any guest call. */
  static void run(Framework fw, Framework.Start start) {
    Vm vm = fw.vm;
    fw.behind.back(); // its task comes to the front
    Intents i = Intents.of(start.intent());
    String access = AccessPrompts.permission(vm, i);
    if (access != null) { fw.prompts.leave(screen -> fw.prompts.specialAccess(screen, access, start.request())); return; }
    if (start.info() == null) { fw.prompts.leave(screen -> fw.prompts.absent(screen, i.action, start.request())); return; }
    Info info = start.info();
    Info declared = info.target() == null ? info : fw.manifest.component(Kind.ACTIVITY, info.target());
    String name = declared == null ? info.target() : declared.name();
    int mode = declared == null ? 0 : declared.launchMode(), flags = i.flags;
    Screen top = fw.stack.peek();
    if (top != null && (flags & NO_USER_ACTION) == 0 && top.resumed) top.leaving = true;
    boolean reuse = start.request() < 0 && top != null;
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
      return;
    }
    if (reuse) {
      Screen same = top.name().equals(name) && !top.finishing ? top : null;
      if (same != null && (mode != 0 || (flags & SINGLE_TOP) != 0)) { renew(fw, same, start, List.of()); return; }
      Screen known = mode >= 2 || (flags & (CLEAR_TOP | REORDER)) != 0 ? find(fw, name) : null;
      if (known != null && (flags & CLEAR_TOP) == 0 && mode < 2) { // REORDER_TO_FRONT keeps the others
        fw.pause(top);
        fw.stack.remove(known);
        fw.stack.push(known);
        renew(fw, known, start, List.of());
        fw.stop(top);
        return;
      }
      if (known != null) {
        if (mode == 0 && (flags & SINGLE_TOP) == 0) { // a standard activity is finished and made again
          List<Screen> gone = above(fw, known);
          known.finishing = true;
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
      start.from().request = -1;
    }
    if ((flags & NO_HISTORY) != 0 && fw.stack.peek() != null) fw.stack.element().noHistory = true;
  }

  /** An activity that is already there gets the intent, below onResume. */
  private static void renew(Framework fw, Screen screen, Framework.Start start, List<Screen> gone) {
    if (!gone.isEmpty()) fw.pause(fw.stack.element());
    else fw.pause(screen);
    for (Screen s : gone) fw.stack.remove(s);
    if (!screen.started) {
      fw.vm.call(screen.activity, "onRestart", "()V");
      screen.lifecycle.run("Start", null);
      screen.started = true;
    }
    fw.vm.call(screen.activity, "onNewIntent", "(" + Intents.TYPE + ")V", start.intent());
    fw.resume(screen);
    for (Screen s : gone) fw.destroy(s);
    fw.dirty = true;
  }

  /** The Context methods of this subject. */
  static Object context(Vm vm, String method, Obj self, Object[] a) {
    int open = method.indexOf('(');
    switch (method.substring(0, open)) {
      case "startActivity" -> start(vm, self, (Obj) a[0], -1);
      case "startActivities" -> { for (Object intent : (Object[]) a[0]) start(vm, self, (Obj) intent, -1); }
      case "startIntentSender" -> PendingIntents.of(vm).send((Obj) a[0], 0, (Obj) a[1], null, null, true);
      default -> { return Platform.MISSING; }
    }
    return null;
  }
}
