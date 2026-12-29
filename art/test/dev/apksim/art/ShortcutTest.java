package dev.apksim.art;

import java.util.ArrayList;
import java.util.List;
import java.util.Objects;

/** A launcher pin belongs to the app, independently of whether it is still published dynamically. */
public final class ShortcutTest {
  private static final String S = "Ljava/lang/String;", TEXT = "Ljava/lang/CharSequence;", CONTEXT = "Landroid/content/Context;";
  private static final String INFO = "Landroid/content/pm/ShortcutInfo;", BUILDER = "Landroid/content/pm/ShortcutInfo$Builder;";
  private static final String INTENT = Intents.TYPE, LIST = "Ljava/util/List;";
  private static final String PIN = "(" + INFO + PendingIntents.SENDER + ")Z", RESULT = "(" + INFO + ")" + INTENT;
  private static final String MAKE = "(" + CONTEXT + "I" + INTENT + "I)" + PendingIntents.TYPE;
  private final Vm vm = new Vm(List.of(), "fixture");
  private final Object context = vm.allocate(CONTEXT);
  private final Object manager = vm.call(context, "getSystemService", "(" + S + ")Ljava/lang/Object;", "shortcut");

  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private void rejected(Runnable action) {
    try {
      action.run();
      throw new AssertionError("accepted invalid shortcut");
    } catch (Vm.Thrown t) {
      if (!vm.isInstance(t.value, "Ljava/lang/IllegalArgumentException;")) throw t;
    }
  }

  private Object shortcut(String id, String label) {
    Object builder = vm.construct(BUILDER, "(" + CONTEXT + S + ")V", context, id);
    if (label != null) {
      vm.call(builder, "setShortLabel", "(" + TEXT + ")" + BUILDER, label);
      vm.call(builder, "setIntent", "(" + INTENT + ")" + BUILDER, vm.construct(INTENT, "(" + S + ")V", "open." + id));
      Object extras = vm.construct(Extras.PERSISTABLE);
      vm.call(extras, "putInt", "(" + S + "I)V", "number", 7);
      vm.call(builder, "setExtras", "(" + Extras.PERSISTABLE + ")" + BUILDER, extras);
    }
    return vm.call(builder, "build", "()" + INFO);
  }

  private List<?> list(String getter) { return (List<?>) Interpreter.identity(vm.call(manager, getter, "()" + LIST)); }
  private Object pinned() {
    List<?> pins = list("getPinnedShortcuts");
    expect(1, pins.size());
    Object info = pins.get(0);
    expect(1, vm.call(info, "isPinned", "()Z"));
    return info;
  }

  private void pinAndNotify() {
    expect(1, vm.call(manager, "isRequestPinShortcutSupported", "()Z"));
    Object full = shortcut("inbox", "Open inbox"), id = shortcut("inbox", null);
    List<Object> delivered = new ArrayList<>();
    Vm.Obj receiver = new Vm.Obj(Broadcasts.TYPE);
    receiver.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onReceive("); }
      public Object call(Vm guest, String key, Object[] words) {
        delivered.add(guest.call(words[2], "getAction", "()" + S));
        expect("inbox", guest.call(pinned(), "getId", "()" + S));
        return null;
      }
    };
    vm.call(context, "registerReceiver", "(" + Broadcasts.TYPE + IntentFilters.TYPE + "I)" + INTENT,
        receiver, vm.construct(IntentFilters.TYPE, "(" + S + ")V", "pin.done"), 4);
    Object done = vm.construct(INTENT, "(" + S + ")V", "pin.done");
    int flags = 0x44000000; // immutable, one-shot
    Object pending = vm.callStatic(PendingIntents.TYPE, "getBroadcast", MAKE, context, 9, done, flags);
    Object sender = vm.call(pending, "getIntentSender", "()" + PendingIntents.SENDER);
    rejected(() -> vm.call(manager, "requestPinShortcut", PIN, id, sender));
    expect(pending, vm.callStatic(PendingIntents.TYPE, "getBroadcast", MAKE, context, 9, done, flags | 0x20000000));
    Object prepared = vm.call(manager, "createShortcutResultIntent", RESULT, full);
    expect("inbox", vm.call(prepared, "getStringExtra", "(" + S + ")" + S, "android.intent.extra.shortcut.ID"));
    expect("Open inbox", vm.call(prepared, "getStringExtra", "(" + S + ")" + S, "android.intent.extra.shortcut.NAME"));
    Object target = vm.call(prepared, "getParcelableExtra", "(" + S + ")Landroid/os/Parcelable;", "android.intent.extra.shortcut.INTENT");
    expect("open.inbox", vm.call(target, "getAction", "()" + S));
    expect(0, list("getPinnedShortcuts").size());
    expect(1, vm.call(manager, "requestPinShortcut", PIN, full, sender));
    expect(null, vm.callStatic(PendingIntents.TYPE, "getBroadcast", MAKE, context, 9, done, flags | 0x20000000));
    expect(List.of(), delivered);
    while (vm.framework.loopers.dispatchNanos(vm.framework.nowNanos(), false)) { /* deliver the callback */ }
    expect(List.of("pin.done"), delivered);
    vm.call(context, "unregisterReceiver", "(" + Broadcasts.TYPE + ")V", receiver);
    expect(1, vm.call(manager, "requestPinShortcut", PIN, id, null));
    expect(0, vm.call(full, "isPinned", "()Z"));
    expect(0, vm.call(pinned(), "isDynamic", "()Z"));
    expect(0, list("getDynamicShortcuts").size());
    Object snapshot = vm.call(pinned(), "getExtras", "()" + Extras.PERSISTABLE);
    vm.call(snapshot, "putInt", "(" + S + "I)V", "number", 42);
    expect(7, vm.call(vm.call(pinned(), "getExtras", "()" + Extras.PERSISTABLE), "getInt", "(" + S + ")I", "number"));
  }

  private void dynamicAndPinned() {
    Object id = shortcut("inbox", null);
    List<String> ids = List.of("inbox");
    expect(1, vm.call(manager, "setDynamicShortcuts", "(" + LIST + ")Z", List.of(shortcut("inbox", "Pinned and dynamic"))));
    expect(1, vm.call(manager, "requestPinShortcut", PIN, id, null));
    expect(1, vm.call(pinned(), "isDynamic", "()Z"));
    for (int flags : new int[]{2, 4, 6}) expect(1, ((List<?>) Interpreter.identity(vm.call(manager, "getShortcuts", "(I)" + LIST, flags))).size());
    vm.call(manager, "removeAllDynamicShortcuts", "()V");
    expect(0, vm.call(pinned(), "isDynamic", "()Z"));
    expect(1, vm.call(manager, "updateShortcuts", "(" + LIST + ")Z", List.of(shortcut("inbox", "Updated"))));
    expect("Updated", vm.call(pinned(), "getShortLabel", "()" + TEXT));
    vm.call(manager, "disableShortcuts", "(" + LIST + TEXT + ")V", ids, "Unavailable");
    expect(0, vm.call(pinned(), "isEnabled", "()Z"));
    expect(1, vm.call(pinned(), "getDisabledReason", "()I"));
    expect("Unavailable", vm.call(pinned(), "getDisabledMessage", "()" + TEXT));
    rejected(() -> vm.call(manager, "requestPinShortcut", PIN, id, null));
    rejected(() -> vm.call(manager, "createShortcutResultIntent", RESULT, id));
    vm.call(manager, "enableShortcuts", "(" + LIST + ")V", ids);
    expect(1, vm.call(pinned(), "isEnabled", "()Z"));
    expect(0, vm.call(pinned(), "getDisabledReason", "()I"));
    expect(1, vm.call(manager, "requestPinShortcut", PIN, id, null));
  }

  public static void main(String[] args) {
    ShortcutTest test = new ShortcutTest();
    try (Database db = test.vm.framework.database; GuestThreads threads = test.vm.threads) {
      test.pinAndNotify();
      test.dynamicAndPinned();
    }
    System.out.println("ShortcutTest: passed");
  }
}
