package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.*;

/** Permission and special access dialogs on the simulated device. */
final class AccessPrompts {
  private final Framework fw;
  private final Vm vm;

  AccessPrompts(Framework fw) {
    this.fw = fw;
    vm = fw.vm;
  }

  // A request belongs to the activity across recreation, and may carry several permission groups.
  private static final class Request {
    Screen screen;
    Deque<Map.Entry<String, List<String>>> groups;
    Request(Screen screen) { this.screen = screen; }
  }
  private final Deque<Request> requests = new ArrayDeque<>();
  boolean hasControl, showDialogs = true;  // showDialogs: also where the policy is not `screen`
  private String policy = "ask";

  void policy(String mode) {
    policy = mode;
    if ("grant".equals(mode)) fw.context.permissions.installGrants();
  }

  /** Another process of the app's, where there is no window: as the default one has it, and a request that waits is asked again. */
  void follow(String mode) {
    if (policy.equals(mode)) return;
    policy = mode;
    askAgain();
  }

  /** The policy for the app's other processes: they have no window, so a dialog in the app's screen is theirs to ask for. */
  String childPolicy() {
    return policy.equals("ask") && showDialogs ? "screen" : policy;
  }

  /** `permission policy screen` asks in the app's screen without a window too, and `ask` no longer does. */
  private boolean asksOnScreen() {
    return showDialogs || policy.equals("screen");
  }

  private Obj prompt;
  private Object question;
  private Screen away; // the app is behind a system screen, a dialog here, and hears of nothing before that closes

  void requestPermissions(Screen screen) {
    requests.add(new Request(screen));
    if (requests.size() == 1) fw.loopers.postMain(this::ask);
  }

  /** No one can answer for an activity gone for good unless a driver can still decide for the package. */
  void finished(Screen owner) {
    Pickers.of(vm).finished(owner);
    returned(owner);
    if (hasControl || requests.isEmpty()) return;
    boolean first = requests.element().screen == owner;
    requests.removeIf(r -> r.screen == owner);
    if (first) {
      prompt = null;
      question = null;
      if (!requests.isEmpty()) fw.loopers.postMain(this::ask);
    }
  }

  /** Preserve the in-flight request before onCreate can ask for the same permission again. */
  void replace(Screen old, Screen next) {
    // The moved picker still covers its new owner. Only closing it releases queued permission requests.
    if (Pickers.of(vm).replace(old, next) && away == old) away = next;
    else returned(old);
    for (Request r : requests) if (r.screen == old) {
      r.screen = next;
      next.permissionRequest = old.permissionRequest;
      next.permissionCode = old.permissionCode;
      if (r == requests.peek() && prompt != null) {
        // closeWindows already removed the old dialog. Its queued callbacks cannot answer the new one.
        prompt = null;
        question = null;
        fw.loopers.postMain(this::ask);
      }
    }
  }

  /** The front activity goes to a system screen. A permission it asks for in the same breath is answered after that. */
  void leave(Framework.Start start, java.util.function.Consumer<Screen> open) {
    Screen front = fw.stack.element();
    leave(open, () -> {
      Screen top = fw.stack.peek();
      if (top != null && top == front.now() && !top.finishing) leave(start, open); // made again before the system's screen was up
      else if (start.from() != null && start.request() >= 0) fw.postAnswer(start.from(), new Framework.Result(start.request(), 0, null));
    });
  }
  /** Behind the lock screen it waits for the unlocking. gone: when that activity ended, was made again or is under another by then. */
  void leave(java.util.function.Consumer<Screen> open, Runnable gone) {
    Screen screen = away = fw.stack.element();
    fw.loopers.postMain(() -> fw.behind.unlocked(() -> {
      if (away == screen && screen == fw.stack.peek() && !screen.finishing) { open.accept(screen); return; }
      returned(screen);
      gone.run();
    }));
  }

  /** The system screen over an activity closed, or went with the activity. What was asked for meanwhile goes on. */
  void returned(Screen screen) {
    if (away != screen) return;
    away = null;
    if (!requests.isEmpty()) fw.loopers.postMain(this::ask);
  }

  private static String shortNames(Collection<String> names) {
    return names.isEmpty() ? "none" : String.join(", ", names.stream().map(s -> s.replaceFirst("^android[.]permission[.]", "")).toList());
  }

  String command(String arg) {
    if (arg.isEmpty() || arg.equals("status")) {
      String waiting = question == null ? "none" : shortNames(requests.element().groups.element().getValue());
      return "waiting: " + waiting + "; granted: " + shortNames(fw.context.permissions.granted());
    }
    String[] args = arg.strip().split("\\s+");
    if (args[0].equals("grant") || args[0].equals("revoke") || args[0].equals("reset")) {
      String result = fw.context.permissions.change(args[0], args);
      if (result.equals("ok")) {
        if (vm.processes != null) vm.processes.permissionsChanged();
        askAgain();
      }
      return result;
    }
    if (args[0].equals("policy")) {
      // How the requests from now on are answered: --permissions, changed. What the app holds stays.
      if (args.length > 2 || args.length == 2 && !args[1].matches("ask|screen|grant|deny")) return "error: usage: permission policy [ask|screen|grant|deny]";
      if (args.length == 2 && !policy.equals(args[1])) {
        follow(args[1]); // one on screen too
        if (vm.processes != null) vm.processes.policyChanged();
      }
      return policy;
    }
    if (!arg.equals("allow") && !arg.equals("deny"))
      return "error: usage: permission [status|allow|deny|grant NAME...|revoke NAME...|reset|policy [ask|screen|grant|deny]]";
    if (question == null) return "error: no permission request is waiting";
    answer(question, arg.equals("allow"));
    return "ok";
  }

  private void askAgain() {
    if (question == null) return;
    question = null;
    if (prompt != null) { vm.call(prompt, "dismiss", "()V"); prompt = null; }
    requests.element().groups = null;
    ask();
  }

  private void answer(Object token, boolean allow) {
    if (question != token) return;
    question = null;
    if (prompt != null) {
      vm.call(prompt, "dismiss", "()V");
      prompt = null;
    }
    fw.context.permissions.answer(requests.element().groups.remove().getValue(), allow);
    if (vm.processes != null) vm.processes.permissionsChanged();
    ask();
  }

  /** One question after the other, then the result of all. */
  private void ask() {
    Request r = requests.peek();
    if (r == null || question != null || away != null) return;
    Screen screen = r.screen;
    String[] names = screen.permissionRequest;
    if (r.groups == null) {
      Permissions permissions = fw.context.permissions;
      int count = vm.processes == null ? 0 : permissions.granted().size();
      r.groups = new ArrayDeque<>(permissions.questions(names).entrySet());
      // A previously granted permission in this group can grant another without a prompt.
      if (vm.processes != null && permissions.granted().size() != count) vm.processes.permissionsChanged();
    }
    boolean alive = fw.stack.contains(screen) && !screen.finishing;
    if ("grant".equals(policy) || "deny".equals(policy)) {
      boolean asked = !r.groups.isEmpty();
      while (!r.groups.isEmpty()) fw.context.permissions.answer(r.groups.remove().getValue(), "grant".equals(policy));
      if (asked && vm.processes != null) vm.processes.permissionsChanged();
    }
    var next = r.groups.peek();
    if (next != null) {
      Object token = question = new Object();
      if (!asksOnScreen() || !alive) {
        System.err.println("[apksim] permission request waiting: " + shortNames(next.getValue())
            + " (answer with the control command `permission allow` or `permission deny`)");
      } else {
        prompt = askAccess(screen, next.getKey(), next.getKey().contains("media") ? "Only media on this simulated device." : "Only on this simulated device.",
            allow -> answer(token, allow));
      }
      return;
    }
    requests.remove();
    if (!requests.isEmpty()) fw.loopers.postMain(this::ask);
    screen.permissionRequest = null;
    if (!alive) return;
    int code = screen.permissionCode;
    int[] result = Arrays.stream(names).mapToInt(fw.context::permission).toArray();
    if (!screen.lifecycle.permitted(code, names, result)) vm.call(screen.activity, "onRequestPermissionsResult", "(I[Ljava/lang/String;[I)V", code, names, result);
  }

  /** The special access an intent asks the system settings for, when this device has a switch for it. */
  static String permission(Vm vm, Intents i) {
    String access = switch (String.valueOf(i.action)) {
      case "android.settings.REQUEST_MANAGE_MEDIA" -> AndroidContext.MANAGE_MEDIA;
      case "android.settings.MANAGE_APP_ALL_FILES_ACCESS_PERMISSION" -> AndroidContext.MANAGE_FILES;
      default -> null;
    };
    return access != null && i.data != null && i.data.text().equals("package:" + vm.framework.context.pkg) ? access : null;
  }

  /** A system screen this device does not have. The notice is the whole screen: leaving it cancels the request. */
  void absent(Screen screen, String action, int request) {
    Runnable close = () -> {
      returned(screen);
      if (request >= 0)
        vm.call(screen.activity, "onActivityResult", "(IILandroid/content/Intent;)V", request, 0, null);
    };
    System.err.println("[apksim] art: this device has no app for " + action);
    dialog(screen, "No app for this action", "This simulated device has no screen for " + action.substring(action.lastIndexOf('.') + 1) + ".", close)
        .setPositiveButton((Object) "OK", click(close)).show();
  }

  void specialAccess(Screen screen, String permission, int request) {
    java.util.function.Consumer<Boolean> answer = allow -> {
      fw.context.specialAccess(permission, allow);
      if (vm.processes != null) vm.processes.permissionsChanged();
      returned(screen);
      // Settings returns RESULT_CANCELED. The caller queries the updated access itself.
      if (request >= 0)
        vm.call(screen.activity, "onActivityResult", "(IILandroid/content/Intent;)V", request, 0, null);
    };
    if (!fw.context.declared(permission)) { answer.accept(false); return; }
    boolean media = AndroidContext.MANAGE_MEDIA.equals(permission);
    askAccess(screen, media ? "Allow media management?" : "Allow access to all files?",
        "Only on this simulated device.", answer);
  }

  private Obj askAccess(Screen screen, String title, String message, java.util.function.Consumer<Boolean> answer) {
    return dialog(screen, title, message, () -> answer.accept(false)).setNegativeButton((Object) "Don’t allow", click(() -> answer.accept(false)))
        .setPositiveButton((Object) "Allow", click(() -> answer.accept(true))).show();
  }

  /** A dialog of the system's own look over the app's screen. Back closes it and the touch outside does nothing. */
  private Dialogs.Builder dialog(Screen screen, String title, String message, Runnable cancel) {
    Obj peer = vm.allocate("Landroid/app/AlertDialog$Builder;");
    vm.call(peer, "<init>", "(Landroid/content/Context;I)V", screen.activity, fw.context.nightMode == 2 ? A.Theme_DeviceDefault_Dialog_Alert : A.Theme_DeviceDefault_Light_Dialog_Alert);
    Dialogs.Builder b = (Dialogs.Builder) peer.data;
    b.modal = true;
    return b.setTitle((Object) title).setMessage((Object) message)
        .setOnCancelListener(Guest.callback("Landroid/content/DialogInterface$OnCancelListener;", (n, a) -> { cancel.run(); return null; }));
  }
  private static Obj click(Runnable task) {
    return Guest.callback("Landroid/content/DialogInterface$OnClickListener;", (n, a) -> { task.run(); return null; });
  }
}
