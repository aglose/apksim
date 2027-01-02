package dev.apksim.art;

import java.io.ByteArrayOutputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

/** Exercises real activity code, callbacks and UI state from the repository's APKs, without an SDK or display. */
public final class FrameworkTest {
  private static volatile long millis;

  private static Framework launch(String name, String device) throws Exception {
    return launchVm(name, device).framework;
  }

  private static Vm launchVm(String name, String device) throws Exception {
    return launchVm(name, device, null);
  }

  private static Vm launchVm(String name, String device, String activity) throws Exception {
    String fixture = name + "-fixture";
    Path path = Path.of("testapks", fixture, fixture + ".apk");
    Apk apk = Apk.read(path);
    var manifest = apk.manifest();
    Vm vm = new Vm(apk.files(), manifest.packageName());
    vm.resources.configure(path, "en-US");
    Framework f = vm.framework;
    f.manifest = manifest;
    f.clock = () -> millis;
    f.device(device);
    f.application(manifest.application());
    f.launch(manifest.activity(activity));
    return vm;
  }

  /** Turn the main loop until nothing is due, as it does between the commands of a driver. */
  private static void settle(Framework f) {
    for (int i = 0; i < 100 && !f.finished() && f.nextDelay() == 0; i++) f.tick();
  }

  private static void expect(String answer, String part) {
    if (!answer.contains(part)) throw new AssertionError("expected " + part + " in " + answer);
  }

  private static void color(Framework f, int x, int y, int expected) {
    var image = f.render();
    int rgb = image.getRGB(x, y);
    image.flush();
    if (expected != rgb) throw new AssertionError("pixel at " + x + "," + y + " was " + Integer.toHexString(rgb));
  }

  // Obfuscated kotlin-reflect reads the app's own @Metadata, method table,
  // and .kotlin_builtins resources. Its internal class names vary across builds.
  private static void kotlinReflection() throws Exception {
    PrintStream previous = System.err;
    ByteArrayOutputStream lines = new ByteArrayOutputStream();
    try (PrintStream log = new PrintStream(lines, true, StandardCharsets.UTF_8)) {
      System.setErr(log);
      Vm vm = launchVm("kotlin-reflect", "phone");
      try (var workers = vm.threads) {
        vm.framework.tick();
        workers.checkFailure();
        Object loader = vm.callStatic("Ljava/lang/ClassLoader;", "getSystemClassLoader", "()Ljava/lang/ClassLoader;");
        if (vm.call(loader, "getResource", "(Ljava/lang/String;)Ljava/net/URL;", "dev/apksim/art/Vm.class") != null)
          throw new AssertionError("host classpath accessible");
        try {
          vm.call(loader, "loadClass", "(Ljava/lang/String;)Ljava/lang/Class;", "dev.apksim.art.Vm");
          throw new AssertionError("host class accessible");
        } catch (Vm.Thrown t) {
          if (!(t.value instanceof ClassNotFoundException)) throw t;
        }
      }
    } finally {
      System.setErr(previous);
    }
    String trace = lines.toString(StandardCharsets.UTF_8);
    expect(trace, "primary constructor's parameters: value: kotlin.String");
    expect(trace, "annotation: true");
  }

  private static void results() throws Exception {
    // The app changes the result after finish, including a nested Bundle and a byte array. The
    // caller should see the original values, even when it finishes itself during onActivityResult.
    PrintStream previous = System.err;
    ByteArrayOutputStream lines = new ByteArrayOutputStream();
    try (PrintStream log = new PrintStream(lines, true, StandardCharsets.UTF_8)) {
      System.setErr(log);
      Vm vm = launchVm("result", "phone");
      Framework f = vm.framework;
      try (var workers = vm.threads) {
        for (int i = 0; i < 1000 && !f.finished(); i++) { // each frame of an animation is a turn
          // The late dialog belongs to a real HandlerThread. Allow it to attach
          // before fast-forwarding the main thread to the cover activity's timer.
          long delay = f.nextDelay();
          if (delay > 0 && workers.active()) {
            long deadline = System.nanoTime() + Math.min(5000, delay) * 1_000_000L;
            while (f.nextDelay() > 0 && System.nanoTime() < deadline) {
              workers.checkFailure();
              Thread.sleep(5);
            }
          }
          millis += f.nextDelay();
          f.tick();
          workers.checkFailure();
        }
        if (!f.finished()) throw new AssertionError("result app did not finish");
      }
    } finally {
      System.setErr(previous);
    }
    String trace = lines.toString(StandardCharsets.UTF_8);
    for (int page : new int[]{1, 2, 3, 4, 5, 7}) {
      String state = page == 3 || page == 4 ? "paused" : "started";
      expect(trace, "result " + page + " " + state + " data=true");
    }
    expect(trace, "nested 106 true");
    expect(trace, "dialogFocus true");
    String sequence = trace.lines().map(line -> line.replace("I/ResultCheck: ", ""))
        .collect(java.util.stream.Collectors.joining("|"));
    // The late dialog belongs to a stopped activity, so its window is never shown and Cover keeps the focus.
    expect(sequence, "cover focus true|cover check true|cover focus false|resume 8|in front 2|in front 1|resume 8|two answered 2 started 1 started|in front 4|resume 8|done");
  }

  private static void loopers() throws InterruptedException {
    var done = new java.util.concurrent.CountDownLatch(1);
    Vm vm = new Vm(java.util.List.of(), "fixture");
    Vm.Obj thread = vm.allocate(Loopers.THREAD);
    vm.call(thread, "<init>", "(Ljava/lang/String;)V", "worker");
    vm.call(thread, "start", "()V");
    Object looper = vm.call(thread, "getLooper", "()Landroid/os/Looper;");
    Object main = vm.callStatic(Loopers.LOOPER, "getMainLooper", "()Landroid/os/Looper;");
    Vm.Obj handler = vm.allocate(Loopers.HANDLER);
    vm.call(handler, "<init>", "(Landroid/os/Looper;)V", looper);
    Vm.Obj task = vm.allocate("Ljava/lang/Runnable;");
    task.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("run()V"); }
      public Object call(Vm guest, String key, Object[] words) {
        if (guest.callStatic(Loopers.LOOPER, "myLooper", "()Landroid/os/Looper;") != looper ||
            guest.callStatic("Ljava/lang/Thread;", "currentThread", "()Ljava/lang/Thread;") != thread ||
            guest.call(looper, "getThread", "()Ljava/lang/Thread;") != thread ||
            !guest.call(thread, "getName", "()Ljava/lang/String;").equals("worker"))
          throw new AssertionError("incorrect worker identity");
        done.countDown();
        return null;
      }
    };
    vm.call(handler, "post", "(Ljava/lang/Runnable;)Z", task);
    boolean ran = done.await(5, java.util.concurrent.TimeUnit.SECONDS);
    vm.threads.checkFailure();
    if (!ran) throw new AssertionError("task was not dispatched");
    if (vm.callStatic(Loopers.LOOPER, "myLooper", "()Landroid/os/Looper;") != main)
      throw new AssertionError("did not restore the main thread");
    vm.call(thread, "quit", "()Z");
    vm.call(thread, "join", "(J)V", 5000L);
    if ((int) vm.call(thread, "isAlive", "()Z") != 0) throw new AssertionError("worker still running");
    if ((int) vm.call(handler, "post", "(Ljava/lang/Runnable;)Z", task) != 0)
      throw new AssertionError("quit looper accepted work");
  }

  private static void parcels() throws Exception {
    Vm vm = launchVm("issues", "phone", ".Cursor");
    expect(vm.framework.nodes(), "cursor end seek short append");
    String type = "Landroid/os/Parcel;";
    Object p = vm.callStatic(type, "obtain", "()" + type);
    for (long n = 0; n < 32; n++) vm.call(p, "writeLong", "(J)V", n << 32 | n + 1);
    vm.call(p, "setDataPosition", "(I)V", 0);
    if (!vm.call(p, "dataAvail", "()I").equals(256) || !vm.call(p, "readInt", "()I").equals(1)
        || !vm.call(p, "readInt", "()I").equals(0) || !vm.call(p, "readLong", "()J").equals(0x100000002L))
      throw new AssertionError("Parcel growth or byte order");
    try {
      vm.call(p, "appendFrom", "(" + type + "II)V", p, 1, Integer.MAX_VALUE);
      throw new AssertionError("accepted overflowing source range");
    } catch (Vm.Thrown e) {
      if (!(e.value instanceof IllegalArgumentException)) throw e;
    }
    vm.call(p, "setDataPosition", "(I)V", Integer.MAX_VALUE);
    if (!vm.call(p, "readLong", "()J").equals(0L)) throw new AssertionError("short read");
    try {
      vm.call(p, "writeInt", "(I)V", 1);
      throw new AssertionError("accepted overflowing position");
    } catch (Vm.Thrown e) {
      if (!(e.value instanceof IllegalArgumentException)) throw e;
    }
    vm.call(p, "recycle", "()V");
  }

  /** One question a group, no more after two refusals, and what the group has already comes unasked. */
  private static void permissionQuestions() throws Exception {
    Vm vm = launchVm("back", "phone");
    Framework f = vm.framework;
    String camera = "android.permission.CAMERA", contacts = "android.permission.READ_CONTACTS", edits = "android.permission.WRITE_CONTACTS";
    for (String name : new String[]{camera, contacts, edits})
      f.manifest.startTag("uses-permission", java.util.Map.of("android:name", name));
    f.manifest.startTag("uses-permission", java.util.Map.of("android:name", "android.permission.BLUETOOTH", "android:maxSdkVersion", "30"));
    if (f.context.permission("android.permission.BLUETOOTH") == 0) throw new AssertionError("gave a permission meant for older versions");
    String other = "org.example.provider.permission.READ_ITEMS", missing = "android.permission.NOT_DEFINED";
    if (f.context.permission(other) == 0) throw new AssertionError("gave an unrequested permission");
    for (String name : new String[]{other, missing, "android.permission.WRITE_SECURE_SETTINGS"})
      f.manifest.startTag("uses-permission", java.util.Map.of("android:name", name));
    if (f.context.permission(other) != 0) throw new AssertionError("missing external install permission");
    if (f.context.permission(missing) == 0 || f.context.permission("android.permission.WRITE_SECURE_SETTINGS") == 0
        || f.context.permission(camera) == 0) throw new AssertionError("gave a restricted or unknown Android permission");
    Object activity = f.stack.element().activity;
    String request = "([Ljava/lang/String;I)V", ask = "(Ljava/lang/String;)Z";
    vm.call(activity, "requestPermissions", request, new String[]{camera, contacts}, 1);
    expect(f.command("nodes"), "to take pictures and record video?");
    f.command("tap-text Don\u2019t allow");
    expect(f.command("nodes"), "to access your contacts?");
    expect(f.command("tap-text Allow"), "tapped");
    if (f.context.permission(camera) == 0 || f.context.permission(contacts) != 0) throw new AssertionError("answers went to the wrong permission");
    if (!vm.call(activity, "shouldShowRequestPermissionRationale", ask, camera).equals(1)) throw new AssertionError("no rationale after a refusal");
    vm.call(activity, "requestPermissions", request, new String[]{camera, edits}, 2);
    expect(f.command("nodes"), "take pictures");
    if (f.context.permission(edits) != 0) throw new AssertionError("the group's other permission was asked for");
    f.command("tap-text Don\u2019t allow");
    vm.call(activity, "requestPermissions", request, new String[]{camera}, 3);
    if (f.command("nodes").contains("take pictures")) throw new AssertionError("asked a third time");
    if (!vm.call(activity, "shouldShowRequestPermissionRationale", ask, camera).equals(0)) throw new AssertionError("rationale after the last refusal");
  }

  private static void permissionPolicy() throws Exception {
    Vm vm = launchVm("back", "phone");
    Framework f = vm.framework;
    String camera = "android.permission.CAMERA", restricted = "android.permission.WRITE_SECURE_SETTINGS";
    for (String name : new String[]{camera, restricted})
      f.manifest.startTag("uses-permission", java.util.Map.of("android:name", name));
    f.prompts.policy("grant");
    if (f.context.permission(camera) != 0 || f.context.permission(restricted) == 0) throw new AssertionError("install grants");
    expect(f.command("permission revoke CAMERA"), "ok");
    expect(f.command("permission grant CAMERA WRITE_SECURE_SETTINGS"), "error:");
    if (f.context.permission(camera) == 0) throw new AssertionError("partial grant");
    expect(f.command("permission grant " + camera), "ok");
    expect(f.command("permission status"), "granted: CAMERA");
    String request = "([Ljava/lang/String;I)V";
    expect(f.command("permission reset"), "ok");
    expect(f.command("permission policy ask"), "ask");
    vm.call(f.stack.element().activity, "requestPermissions", request, new String[]{camera}, 1);
    expect(f.command("nodes"), "take pictures");
    expect(f.command("permission policy never"), "error: usage");
    expect(f.command("permission policy grant"), "grant"); // the one on screen too
    if (f.command("nodes").contains("take pictures")) throw new AssertionError("still asks");
    expect(f.command("permission status"), "waiting: none; granted: CAMERA");
    expect(f.command("permission policy"), "grant");
    expect(f.command("permission reset"), "ok");
    for (String policy : new String[]{"deny", "grant"}) {
      f.prompts.policy(policy);
      expect(f.command("permission revoke CAMERA"), "ok");
      vm.call(f.stack.element().activity, "requestPermissions", "([Ljava/lang/String;I)V", new String[]{camera}, 1);
      expect(f.command("permission status"), "waiting: none");
      if ((f.context.permission(camera) == 0) != policy.equals("grant")) throw new AssertionError(policy);
    }
  }

  /** A headless driver may inspect the app and recreate it before answering a permission request. */
  private static void permissionControl() throws Exception {
    Vm vm = launchVm("back", "phone");
    Framework f = vm.framework;
    f.prompts.hasControl = true;
    f.prompts.showDialogs = false;
    String camera = "android.permission.CAMERA", contacts = "android.permission.READ_CONTACTS";
    for (String name : new String[]{camera, contacts})
      f.manifest.startTag("uses-permission", java.util.Map.of("android:name", name));
    String request = "([Ljava/lang/String;I)V";
    Screen initial = f.stack.element();
    vm.call(initial.activity, "requestPermissions", request, new String[]{camera, contacts}, 1);
    expect(f.command("permission"), "waiting: CAMERA; granted: none");
    expect(f.command("permission policy screen"), "screen"); // a dialog without a window too
    expect(f.command("nodes"), "take pictures");
    expect(f.command("permission policy ask"), "ask");
    if (f.command("nodes").contains("take pictures") || f.context.permission(camera) == 0)
      throw new AssertionError("a pending permission changed the screen or was granted");
    f.command("recreate");
    expect(f.command("permission status"), "waiting: CAMERA;");
    if (initial == f.stack.element() || f.stack.element().permissionRequest == null)
      throw new AssertionError("the new activity did not inherit its request");
    // A second call gets an empty result even if its code and permissions match the first exactly.
    Screen current = f.stack.element();
    vm.call(current.activity, "requestPermissions", request, new String[]{camera, contacts}, 1);
    var callbacks = new java.util.ArrayList<Object[]>();
    current.activity.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onRequestPermissionsResult("); }
      public Object call(Vm v, String key, Object[] words) { callbacks.add(words); return null; }
    };
    try { f.tick(); } finally { current.activity.data = current; }
    if (callbacks.size() != 1 || !callbacks.get(0)[1].equals(1) || ((String[]) callbacks.get(0)[2]).length != 0
        || ((int[]) callbacks.get(0)[3]).length != 0) throw new AssertionError("missing empty result for repeated call");
    expect(f.command("permission deny"), "ok");
    expect(f.command("permission"), "waiting: READ_CONTACTS; granted: none");
    f.command("process-death");
    expect(f.command("permission allow"), "ok");
    expect(f.command("permission"), "waiting: none; granted: READ_CONTACTS");
    if (f.context.permission(camera) == 0 || f.context.permission(contacts) != 0 || f.stack.element().permissionRequest != null)
      throw new AssertionError("wrong results after recreation");
    expect(f.command("permission allow"), "error:");
    f.prompts.showDialogs = true;
    vm.call(f.stack.element().activity, "requestPermissions", request, new String[]{camera}, 2);
    expect(f.command("nodes"), "take pictures");
    f.command("recreate");
    expect(f.command("nodes"), "take pictures");
    expect(f.command("permission allow"), "ok");
    if (f.command("nodes").contains("take pictures") || f.context.permission(camera) != 0)
      throw new AssertionError("the control command did not answer the visible question");
  }

  private static void pickerRecreation() throws Exception {
    Vm vm = launchVm("back", "phone");
    Framework f = vm.framework;
    f.prompts.showDialogs = false;
    f.manifest.startTag("uses-permission", java.util.Map.of("android:name", Pickers.CAMERA));
    Screen first = f.stack.element();
    Intents open = new Intents();
    open.action = "android.intent.action.OPEN_DOCUMENT";
    open.mimeType = "*/*";
    Launches.start(vm, first.activity, Intents.peer(open), 12);
    settle(f);
    vm.call(first.activity, "requestPermissions", "([Ljava/lang/String;I)V", new String[]{Pickers.CAMERA}, 13);
    f.recreateStack();
    settle(f);
    expect(f.command("permission"), "waiting: none");
    expect(f.command("pick cancel"), "cancel");
    expect(f.command("permission"), "waiting: CAMERA");
    expect(f.command("permission deny"), "ok");
  }

  private static void shareRecreation() throws Exception {
    Vm vm = launchVm("back", "phone");
    Framework f = vm.framework;
    Intents share = new Intents();
    share.action = "android.intent.action.SEND";
    share.mimeType = "text/plain";
    Screen first = f.stack.element();
    Launches.start(vm, first.activity, Intents.peer(share), 14);
    f.recreateStack();
    // A caller off the main thread can have read the old screen before recreation and post its reply after.
    Thread sender = new Thread(() -> f.postAnswer(first, new Framework.Result(15, 0, null)), "apksim-test-share");
    sender.start();
    sender.join();
    f.recreateStack();
    Screen replacement = f.stack.element();
    f.pause(replacement);
    f.tick();
    if (replacement.results.size() != 2 ||
        !replacement.results.containsAll(java.util.List.of(new Framework.Result(14, 0, null), new Framework.Result(15, 0, null))))
      throw new AssertionError("lost or repeated share cancellation after recreation: " + replacement.results);
  }

  private static void abandonedPermission() throws Exception {
    Vm vm = launchVm("back", "phone");
    Framework f = vm.framework;
    String camera = "android.permission.CAMERA";
    f.manifest.startTag("uses-permission", java.util.Map.of("android:name", camera));
    Screen first = f.stack.element();
    f.launch(f.manifest.activity(null));
    Screen next = f.stack.element();
    String request = "([Ljava/lang/String;I)V";
    vm.call(next.activity, "requestPermissions", request, new String[]{camera}, 7);
    expect(f.command("nodes"), "take pictures");
    next.finish();
    vm.call(first.activity, "requestPermissions", request, new String[]{camera}, 8);
    expect(f.command("nodes"), "take pictures");
    expect(f.command("tap-text Allow"), "tapped");
    if (first.permissionRequest != null || f.context.permission(camera) != 0)
      throw new AssertionError("the abandoned request stranded the next activity");
  }

  /** A driver's configuration change includes stopped callers. A guest Activity.recreate only targets itself. */
  private static void recreateStack() throws Exception {
    Vm vm = launchVm("back", "phone");
    Framework f = vm.framework;
    Screen parent = f.stack.element();
    Vm.Obj intent = Intents.explicit(f.context.pkg, f.context.pkg + ".Second");
    vm.call(parent.activity, "startActivityForResult", "(Landroid/content/Intent;I)V", intent, 31);
    expect(f.command("stack"), ".Second=resumed; dev.apksim.backfixture.Main=stopped");
    Screen child = f.stack.element();
    vm.call(child.activity, "recreate", "()V");
    f.tick();
    if (f.stack.element() == child || f.stack.getLast() != parent)
      throw new AssertionError("Activity.recreate must only replace its caller");
    child = f.stack.element();
    parent.results.add(new Framework.Result(99, -1, null)); // one that finished between them
    f.command("recreate");
    if (f.stack.getLast().results.size() != 1) throw new AssertionError("a covered activity heard a result as it was recreated");
    expect(f.command("stack"), ".Second=resumed; dev.apksim.backfixture.Main=stopped");
    Screen next = f.stack.element(), caller = f.stack.getLast();
    if (f.stack.size() != 2 || next == child || caller == parent || !next.resumed || caller.started || caller.resumed)
      throw new AssertionError("configuration change lost the activity order or lifecycle");
    if (next.caller != caller || next.request != 31)
      throw new AssertionError("the result would be sent to a destroyed activity");
    next.finish();
    expect(f.command("nodes"), "OPEN SECOND");
    if (!caller.resumed || !caller.results.isEmpty()) throw new AssertionError("caller did not resume and receive its result");

    // A lifecycle callback can also start an activity before the current configuration change has finished.
    vm.call(caller.activity, "startActivityForResult", "(Landroid/content/Intent;I)V", intent, 32);
    f.recreateStack();
    f.tick();
    if (f.stack.size() != 2 || f.stack.getLast() == caller || f.stack.element().caller != f.stack.getLast()
        || f.stack.element().request != 32) throw new AssertionError("queued launch kept the old caller");
  }

  /** Another thread walks the stack for finishAffinity() while the main one makes the activities again or moves one: it sees each once. */
  private static void stackOfAnotherThread() throws Exception {
    Vm vm = launchVm("back", "phone");
    Framework f = vm.framework;
    Vm.Obj intent = Intents.explicit(f.context.pkg, f.context.pkg + ".Second");
    for (int i = 0; i < 2; i++) {
      Launches.start(vm, f.stack.element().activity, intent, -1);
      f.tick();
    }
    List<Runnable> changes = List.of(f::recreateStack, () -> f.toFront(f.stack.getLast()), () -> f.destroy(f.stack.getLast()));
    for (Runnable change : changes) {
      List<Screen> before = List.copyOf(f.stack), seen = new ArrayList<>();
      var walk = f.stack.iterator();
      seen.add(walk.next());
      change.run();
      while (walk.hasNext()) seen.add(walk.next());
      if (!seen.equals(before)) throw new AssertionError("a walk of " + before.size() + " activities saw " + seen.size());
    }
  }

  private static void guestMedia() throws Exception {
    Vm vm = launchVm("back", "phone");
    Framework f = vm.framework;
    String images = "android.permission.READ_MEDIA_IMAGES", videos = "android.permission.READ_MEDIA_VIDEO";
    f.manifest.startTag("uses-permission", java.util.Map.of("android:name", images));
    Object activity = f.stack.element().activity;
    String request = "([Ljava/lang/String;I)V";
    String[] names = {images, videos};
    vm.call(activity, "requestPermissions", request, names, 1);
    expect(f.command("nodes"), "Allow access to media?");
    f.command("back");
    if (f.context.permission(images) == 0) throw new AssertionError("back granted media access");
    vm.call(activity, "requestPermissions", request, names, 2);
    expect(f.command("tap-text Allow"), "tapped");
    if (f.context.permission(images) != 0 || f.context.permission(videos) == 0)
      throw new AssertionError("media permission declaration not enforced");

    vm.storage.directory("/sdcard/Pictures");
    vm.storage.directory("/sdcard/Android/data/test/files");
    for (String path : new String[]{"Pictures/a.jpg", "Pictures/b.png", "Pictures/c.mp4", "Android/data/test/files/private.jpg"}) {
      vm.call(vm.storage.file("/sdcard/" + path), "createNewFile", "()Z");
      vm.storage.setAttr("/sdcard/" + path, "apksim.pushed", new byte[]{1});
    }
    Object resolver = vm.call(activity, "getContentResolver", "()Landroid/content/ContentResolver;");
    Object uri = vm.callStatic("Landroid/provider/MediaStore$Files;", "getContentUri",
        "(Ljava/lang/String;)Landroid/net/Uri;", "external");
    Object options = vm.construct(Extras.BUNDLE);
    vm.call(options, "putStringArray", "(Ljava/lang/String;[Ljava/lang/String;)V", "android:query-arg-sort-columns", new String[]{"_id"});
    vm.call(options, "putInt", "(Ljava/lang/String;I)V", "android:query-arg-sort-direction", 1);
    Object cursor = vm.call(resolver, "query",
        "(Landroid/net/Uri;[Ljava/lang/String;Landroid/os/Bundle;Landroid/os/CancellationSignal;)Landroid/database/Cursor;",
        uri, new String[]{"_display_name"}, options, null);
    if ((int) vm.call(cursor, "getCount", "()I") != 2 || (int) vm.call(cursor, "moveToNext", "()Z") != 1
        || !"b.png".equals(vm.call(cursor, "getString", "(I)Ljava/lang/String;", 0)))
      throw new AssertionError("wrong guest media rows");
    vm.call(cursor, "close", "()V");

    f.manifest.startTag("uses-permission", java.util.Map.of("android:name", AndroidContext.MANAGE_MEDIA));
    Object intent = vm.construct(Extras.INTENT);
    vm.call(intent, "setAction", "(Ljava/lang/String;)" + Extras.INTENT, "android.settings.REQUEST_MANAGE_MEDIA");
    vm.call(intent, "setData", "(" + Extras.URI_TYPE + ")" + Extras.INTENT,
        GuestUri.parse("package:" + f.context.pkg));
    vm.call(activity, "startActivityForResult", "(" + Extras.INTENT + "I)V", intent, 3);
    // A permission asked for in the same breath is answered once the app is back from the system's screen.
    vm.call(activity, "requestPermissions", "([Ljava/lang/String;I)V", new String[]{"android.permission.WRITE_EXTERNAL_STORAGE"}, 4);
    f.tick();
    expect(f.command("nodes"), "Allow media management?");
    if (f.stack.element().permissionRequest == null) throw new AssertionError("answered behind a system screen");
    expect(f.command("tap-text Allow"), "tapped");
    if ((int) vm.callStatic("Landroid/provider/MediaStore;", "canManageMedia", "(Landroid/content/Context;)Z", activity) != 1
        || f.context.permission(AndroidContext.MANAGE_FILES) == 0)
      throw new AssertionError("special media access scope");
    f.tick();
    if (f.stack.element().permissionRequest != null) throw new AssertionError("request forgotten behind a system screen");
    vm.threads.close();
  }

  public static void main(String[] args) throws Exception {
    // Exercise the same DEX as scripts/art-issues.py, including the Windows standalone build.
    expect(launch("issues", "phone").nodes(), "guard passed");
    expect(launchVm("issues", "phone", ".Pool").framework.nodes(), "pool passed");
    parcels();
    permissionQuestions();
    permissionPolicy();
    permissionControl();
    abandonedPermission();
    shareRecreation();
    pickerRecreation();
    recreateStack();
    stackOfAnotherThread();
    guestMedia();
    Framework tags = launchVm("issues", "phone", ".Ids").framework;
    for (int tag : new int[]{1, 158, 1460}) expect(tags.nodes(), "tag " + tag + "\"");

    // Phone's first key goes to the first view. A TV has initial focus. cell12 consumes UP in a DEX listener.
    for (String device : new String[]{"phone", "tv"}) {
      Framework f = launch("focus", device);
      if (device.equals("phone")) f.command("key DPAD_RIGHT");
      f.command("key DPAD_RIGHT");
      f.command("key DPAD_RIGHT");
      f.command("key DPAD_DOWN");
      f.command("key DPAD_UP");
      f.tick();
      int lastColumn = device.equals("phone") ? 550 : 1282;
      color(f, lastColumn, 204, 0xffffcc00);
      color(f, lastColumn, 190, 0xffededf6); // the window behind the cell: the row starts under the title bar
      f.command("key DPAD_LEFT");
      f.tick();
      color(f, lastColumn, 204, 0xffededf6);
    }

    Framework capture = launch("keyboard", "phone");
    capture.tick();
    Win win = capture.windows.top();
    if (win.root.getLayoutParams() != win.params) throw new AssertionError("window root layout params");
    String renderer = "Landroid/graphics/HardwareRenderer;";
    if ((int) capture.vm.callStatic(renderer, "isDrawingEnabled", "()Z") != 1) throw new AssertionError("initial drawing");
    boolean[] committed = {false};
    win.observers().registerFrameCommitCallback((Runnable) () -> committed[0] = true);
    capture.vm.callStatic(renderer, "setDrawingEnabled", "(Z)V", 0);
    capture.invalidate();
    capture.tick();
    if (committed[0] || (int) capture.vm.callStatic(renderer, "isDrawingEnabled", "()Z") != 0)
      throw new AssertionError("committed a disabled frame");
    capture.vm.callStatic(renderer, "setDrawingEnabled", "(Z)V", 1);
    capture.tick();
    if (!committed[0]) throw new AssertionError("did not resume drawing");
    Path keyboardApk = Path.of("testapks/keyboard-fixture/keyboard-fixture.apk");
    capture.vm.instrumentation = new InstrumentationApi(capture.vm, keyboardApk, "en-US", Apk.read(keyboardApk).manifest(), java.util.Map.of());
    var ui = UiAutomation.of(capture.vm);
    String bitmap = "()Landroid/graphics/Bitmap;";
    var screenshot = Bitmaps.image(capture.vm.call(ui, "takeScreenshot", bitmap));
    if (screenshot.getWidth() != capture.width || screenshot.getHeight() != capture.height ||
        !java.util.Arrays.equals(Bitmaps.pixels(screenshot), Bitmaps.pixels(capture.render())))
      throw new AssertionError("automation screen differs from displayed frame");
    win.params.flags |= 0x2000;
    if (capture.vm.call(ui, "takeScreenshot", bitmap) != null) throw new AssertionError("secure window captured");
    capture.vm.threads.close();
    capture.database.close();

    Framework injected = launch("keyboard", "phone");
    injected.tick();
    try {
      TestInput.send(injected.vm, "sendKeyDownUpSync", 29);
      throw new AssertionError("main-thread injection must be refused");
    } catch (Vm.Thrown expected) { expect(expected.getMessage(), "main application thread"); }
    for (int action : new int[]{0, 1})
      if (!TestInput.inject(injected, Keys.make(injected.vm, action, 29, 0).peer, false))
        throw new AssertionError("key injection failed");
    if (injected.windows.touchMode) throw new AssertionError("a typing key must leave touch mode");
    expect(injected.nodes(), "\"a\"");
    var checkButton = Nodes.read(injected.windows.top().root).stream()
        .filter(n -> "Check keyboard".equalsIgnoreCase(n.text())).findFirst().orElseThrow(() -> new AssertionError(injected.nodes())).bounds();
    for (int action : new int[]{0, 1}) {
      Motion tap = Motion.make(injected.vm, action, millis, millis,
          (float) checkButton.getCenterX(), (float) checkButton.getCenterY());
      TestInput.inject(injected, tap.peer, false);
      InstrumentationApi.idle(injected.vm);
    }
    if (!injected.windows.touchMode) throw new AssertionError("touch must restore touch mode");
    expect(injected.nodes(), "ime: visible=false");

    Framework keyboard = launch("keyboard", "phone");
    keyboard.command("type quote \" and slash \\");
    expect(keyboard.nodes(), "quote \\\" and slash \\\\");
    keyboard.command("keyboard soft on");
    keyboard.command("keyboard show");
    keyboard.command("tap-text Check keyboard");
    expect(keyboard.nodes(), "ime: visible=true");
    keyboard.command("tap-text Hide keyboard");
    millis += 699;
    expect(keyboard.command("nodes"), "ime: visible=true");
    millis++;
    expect(keyboard.command("nodes"), "ime: visible=false");

    Framework back = launch("back", "phone");
    millis += 300;
    back.command("back");
    expect(back.command("activity"), ".Main");
    back.command("tap-text Open second");
    expect(back.command("stack"), ".Second=resumed; dev.apksim.backfixture.Main=stopped");
    back.command("key BACK");
    expect(back.command("stack"), ".Main=resumed");

    loopers();
    results();
    kotlinReflection();
    expect(launch("gaps", "phone").nodes(), "gaps fixture");
    expect(launch("push", "phone").nodes(), "Push fixture");
    color(launch("navbar", "phone"), 500, 500, 0xff2060a0);
    expect(launch("reader", "phone").command("nodes"), "desc=\"Movement, 0 of 2\"");
    // Optional large multidex APK. Use its actual custom Application, then launch Kotlin View activities.
    if (args.length == 1) {
      Apk apk = Apk.read(Path.of(args[0]));
      Vm vm = new Vm(apk.files(), apk.manifest().packageName());
      vm.resources.configure(Path.of(args[0]), "en-US");
      Framework f = vm.framework;
      f.manifest = apk.manifest();
      f.application(f.manifest.application());
      // The APK's MainScope loads its coroutine dispatcher from META-INF/services,
      // invokes Handler.createAsync reflectively and collects a Flow on the main queue.
      f.launch(f.manifest.activity("FoldActivity"));
      settle(f);
      String fold = f.command("nodes");
      expect(fold, "fold: none");
      expect(fold, "layouts: 1");
      expect(fold, "hinge: no sensor");
      f.command("back");
      f.tick();
      vm.threads.checkFailure();
      if (!vm.assignable("Landroid/window/OnBackAnimationCallback;", "Landroid/window/OnBackInvokedCallback;"))
        throw new AssertionError("predictive back callback is not a back callback");
      Object page = vm.findClass(f.manifest.packageName() + ".ViewAnimationsActivity$Page", false);
      int flags = (int) vm.call(page, "getModifiers", "()I");
      if (!java.lang.reflect.Modifier.isStatic(flags) || !java.lang.reflect.Modifier.isPublic(flags))
        throw new AssertionError("missing DEX inner class modifiers: " + flags);
      f.launch(f.manifest.activity("TouchesActivity"));
      f.command("tap 220 330");
      expect(f.command("nodes"), "DOWN 0 0/1; UP 0 0/1");
      f.command("pinch 400 500 100 200");
      expect(f.command("nodes"), "POINTER_DOWN 1 0/1 1/1; MOVE 0 0/1 1/1; POINTER_UP 1 0/1 1/1; UP 0 0/1");
      f.command("back");
      f.tick();
      f.launch(f.manifest.activity("SecondActivity"));
      f.command("tap-text Tap 1");
      expect(f.nodes(), "Stack 1: 1 taps");
      f.command("recreate");
      expect(f.command("nodes"), "Stack 1: 1 taps");
      f.command("tap-text Deeper");
      expect(f.command("nodes"), "Stack 2: 0 taps");
      f.command("back");
      expect(f.command("nodes"), "Stack 1: 1 taps");
      f.command("back");
      f.tick();
      f.launch(f.manifest.activity("LoginActivity"));
      f.command("tap-text Username");
      f.command("type tester");
      f.command("tap-text Password");
      f.command("type apksim-test");
      if (f.nodes().contains("apksim-test")) throw new AssertionError("unmasked password");
      f.command("tap-text Sign in");
      expect(f.command("nodes"), "Signed in as tester");
      f.command("tap-text Account");
      expect(f.command("nodes"), "Account: tester");
      f.command("back");
      f.command("back");
      f.tick();
      f.launch(f.manifest.activity("RecreateActivity"));
      f.command("tap-text Recreate twice");
      expect(f.command("nodes"), "recreate: instances 2, live 1");
      f.command("tap-text Recreate from onCreate");
      expect(f.command("nodes"), "recreate: instances 4, live 1");
      vm.threads.checkFailure();
      vm.threads.close();
    }
    System.out.println("ART framework checks passed");
  }
}
