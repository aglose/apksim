package dev.apksim.art;

import dev.apksim.dex.DexFile;
import java.nio.file.Path;
import java.util.List;
import java.util.Objects;

/** Readable notification policy without Do Not Disturb access, and channel group lifetime. */
public final class NotificationPolicyTest {
  private static final String POLICY = "Landroid/app/NotificationManager$Policy;", CHANNEL = "Landroid/app/NotificationChannel;",
      GROUP = "Landroid/app/NotificationChannelGroup;", NOTE = "Landroid/app/Notification;", STRING = "Ljava/lang/String;";

  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static void denied(Vm vm, Runnable action) {
    try { action.run(); throw new AssertionError("expected SecurityException"); }
    catch (Vm.Thrown t) { if (!vm.isInstance(t.value, "Ljava/lang/SecurityException;")) throw t; }
  }

  private static void policy(Vm vm, Object manager) {
    expect(0, vm.call(manager, "isNotificationPolicyAccessGranted", "()Z"));
    Object policy = vm.call(manager, "getNotificationPolicy", "()" + POLICY);
    Object consolidated = vm.call(manager, "getConsolidatedNotificationPolicy", "()" + POLICY);
    expect(1, vm.call(policy, "equals", "(Ljava/lang/Object;)Z", consolidated));
    expect(380, vm.get(DexFile.fieldRef(POLICY, "I", "priorityCategories"), policy));
    expect(159, vm.get(DexFile.fieldRef(POLICY, "I", "suppressedVisualEffects"), policy));
    for (String field : List.of("priorityCallSenders", "priorityMessageSenders", "priorityConversationSenders"))
      expect(2, vm.get(DexFile.fieldRef(POLICY, "I", field), policy));
    denied(vm, () -> vm.call(manager, "setNotificationPolicy", "(" + POLICY + ")V", policy));
    denied(vm, () -> vm.call(manager, "setInterruptionFilter", "(I)V", 2));
    denied(vm, () -> vm.call(manager, "getAutomaticZenRules", "()Ljava/util/Map;"));
    expect(1, vm.call(manager, "getCurrentInterruptionFilter", "()I"));
  }

  public static void main(String[] args) throws Exception {
    Apk apk = Apk.read(Path.of("testapks/platform-fixture/platform-fixture.apk"));
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.networkAllowed = vm.network = false;
    vm.framework.manifest = apk.manifest();
    Object app = vm.allocate("Landroid/content/Context;");
    Object manager = vm.call(app, "getSystemService", "(" + STRING + ")Ljava/lang/Object;", "notification");
    policy(vm, manager);
    vm.framework.context.permissions.answer(List.of(AndroidContext.NOTIFY), true);
    policy(vm, manager);
    Object group = vm.construct(GROUP, "(" + STRING + "Ljava/lang/CharSequence;)V", "work", "Work");
    vm.call(manager, "createNotificationChannelGroup", "(" + GROUP + ")V", group);
    for (String name : List.of("first", "foreground")) {
      Object channel = vm.construct(CHANNEL, "(" + STRING + "Ljava/lang/CharSequence;I)V", name, name, 3);
      vm.call(channel, "setGroup", "(" + STRING + ")V", "work");
      vm.call(channel, "setBypassDnd", "(Z)V", 1);
      vm.call(manager, "createNotificationChannel", "(" + CHANNEL + ")V", channel);
      Object saved = vm.call(manager, "getNotificationChannel", "(" + STRING + ")" + CHANNEL, name);
      expect(0, vm.call(saved, "canBypassDnd", "()Z"));
    }
    Object builder = vm.construct("Landroid/app/Notification$Builder;", "(Landroid/content/Context;" + STRING + ")V", app, "foreground");
    Object notification = vm.call(builder, "build", "()" + NOTE);
    vm.call(manager, "foreground", "(I" + NOTE + ")V", 3, notification);
    denied(vm, () -> vm.call(manager, "deleteNotificationChannelGroup", "(" + STRING + ")V", "work"));
    Object kept = vm.call(manager, "getNotificationChannelGroup", "(" + STRING + ")" + GROUP, "work");
    expect(2, vm.call(vm.call(kept, "getChannels", "()Ljava/util/List;"), "size", "()I"));
    vm.call(manager, "foreground", "(I" + NOTE + ")V", 3, null);
    vm.call(manager, "deleteNotificationChannelGroup", "(" + STRING + ")V", "work");
    expect(null, vm.call(manager, "getNotificationChannelGroup", "(" + STRING + ")" + GROUP, "work"));
    expect(0, vm.call(vm.call(manager, "getNotificationChannels", "()Ljava/util/List;"), "size", "()I"));
    System.out.println("NotificationPolicyTest: passed");
  }
}
