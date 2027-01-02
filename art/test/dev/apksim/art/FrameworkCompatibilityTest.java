package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.*;

/** Framework startup, guest-only delivery and view state with no host Android dependencies. */
public final class FrameworkCompatibilityTest {
  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static Obj callback(String method, List<Object> received) {
    Obj listener = new Obj("Ljava/lang/Object;");
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith(method + "("); }
      public Object call(Vm vm, String key, Object[] words) { received.add(words[words.length - 1]); return null; }
    };
    return listener;
  }

  private static void preferences(Vm vm, Obj app) {
    String prefs = "Landroid/content/SharedPreferences;", editor = "Landroid/content/SharedPreferences$Editor;";
    Object file = vm.callStatic("Landroid/preference/PreferenceManager;", "getDefaultSharedPreferences",
        "(Landroid/content/Context;)" + prefs, app);
    expect(file, vm.call(app, "getSharedPreferences", "(Ljava/lang/String;I)" + prefs, "fixture_preferences", 0));
    String listener = "(Landroid/content/SharedPreferences$OnSharedPreferenceChangeListener;)V";
    List<Object> received = new ArrayList<>();
    Obj target = callback("onSharedPreferenceChanged", received);
    vm.call(file, "registerOnSharedPreferenceChangeListener", listener, target);
    Object edit = vm.call(file, "edit", "()" + editor);
    int bits = Float.floatToRawIntBits(-0.75f);
    for (int i = 0; i < 2; i++) {
      vm.call(edit, "putFloat", "(Ljava/lang/String;F)" + editor, "ratio", bits);
      vm.call(edit, "apply", "()V");
    }
    expect(List.of("ratio"), received);
    expect(bits, vm.call(file, "getFloat", "(Ljava/lang/String;F)F", "ratio", 0));
    expect(bits, vm.call(file, "getFloat", "(Ljava/lang/String;F)F", "missing", bits));
    expect(-0.75f, ((Map<?, ?>) vm.call(file, "getAll", "()Ljava/util/Map;")).get("ratio"));
    vm.call(file, "unregisterOnSharedPreferenceChangeListener", listener, target);
    vm.call(edit, "clear", "()" + editor);
    expect(1, vm.call(edit, "commit", "()Z"));
    expect(List.of("ratio"), received);
  }

  private static void disabledAutofill(Vm vm, Obj app) {
    String type = "Landroid/view/autofill/AutofillManager;";
    String byName = "(Ljava/lang/String;)Ljava/lang/Object;";
    Obj manager = (Obj) vm.call(app, "getSystemService", byName, "autofill");
    expect(type, manager.type);
    expect(manager, vm.call(app, "getSystemService", "(Ljava/lang/Class;)Ljava/lang/Object;", new Vm.Type(type)));
    for (String query : List.of("isEnabled", "isAutofillSupported", "hasEnabledAutofillServices"))
      expect(0, vm.call(manager, query, "()Z"));
    expect(null, vm.call(manager, "getAutofillServiceComponentName", "()Landroid/content/ComponentName;"));
    String observer = "Landroid/view/autofill/AutofillManager$AutofillCallback;";
    Obj callback = vm.construct(observer);
    vm.call(manager, "registerCallback", "(" + observer + ")V", callback);
    Obj field = vm.allocate("Landroid/widget/EditText;");
    vm.call(field, "<init>", "(Landroid/content/Context;)V", app);
    for (String event : List.of("notifyViewEntered", "requestAutofill", "notifyValueChanged", "notifyViewExited"))
      vm.call(manager, event, "(Landroid/view/View;)V", field);
    vm.call(manager, "commit", "()V");
    vm.call(manager, "cancel", "()V");
    vm.call(manager, "unregisterCallback", "(" + observer + ")V", callback);
    expect(0, vm.call(manager, "isEnabled", "()Z"));
  }

  private static Obj service(Vm vm, Obj app, String name, String type) {
    Obj manager = (Obj) vm.call(app, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", name);
    expect(type, manager == null ? null : manager.type);
    expect(manager, vm.call(app, "getSystemService", "(Ljava/lang/Class;)Ljava/lang/Object;", new Vm.Type(type)));
    return manager;
  }

  private static void rejects(Class<?> error, Runnable action) {
    try {
      action.run();
      throw new AssertionError("expected " + error);
    } catch (Vm.Thrown e) {
      if (!error.isInstance(e.value)) throw e;
    }
  }

  private static void guestDevices(Vm vm, Obj app) {
    Obj virtual = service(vm, app, "virtualdevice", "Landroid/companion/virtual/VirtualDeviceManager;");
    expect(List.of(), vm.call(virtual, "getVirtualDevices", "()Ljava/util/List;"));
    expect(null, vm.call(virtual, "getVirtualDevice", "(I)Landroid/companion/virtual/VirtualDevice;", 0));
    Obj vpn = service(vm, app, "vpn_management", "Landroid/net/VpnManager;");
    expect(null, vm.call(vpn, "getProvisionedVpnProfileState", "()Landroid/net/VpnProfileState;"));
    rejects(SecurityException.class, () -> vm.call(vpn, "startProvisionedVpnProfileSession", "()Ljava/lang/String;"));

    Obj serial = service(vm, app, "serial", "Landroid/hardware/serial/SerialManager;");
    expect(List.of(), vm.call(serial, "getPorts", "()Ljava/util/List;"));
    List<Object> work = new ArrayList<>(), results = new ArrayList<>();
    Obj executor = callback("execute", work);
    Obj port = vm.allocate("Ljava/lang/Object;");
    String portType = "Landroid/hardware/serial/SerialPortListener;";
    Runnable connect = () -> vm.call(serial, "registerSerialPortListener",
        "(Ljava/util/concurrent/Executor;" + portType + ")V", executor, port);
    connect.run();
    rejects(IllegalStateException.class, connect);
    vm.call(serial, "unregisterSerialPortListener", "(" + portType + ")V", port);
    connect.run();
    vm.call(serial, "unregisterSerialPortListener", "(" + portType + ")V", port);
    expect(List.of(), work);

    Obj vcn = service(vm, app, "vcn_management", "Landroid/net/vcn/VcnManager;");
    expect(List.of(), vm.call(vcn, "getConfiguredSubscriptionGroups", "()Ljava/util/List;"));
    Obj group = vm.construct("Landroid/os/ParcelUuid;", "(Ljava/util/UUID;)V", new UUID(100, 500));
    rejects(SecurityException.class, () -> vm.call(vcn, "clearVcnConfig", "(Landroid/os/ParcelUuid;)V", group));
    Obj status = callback("onStatusChanged", results);
    String statusType = "Landroid/net/vcn/VcnManager$VcnStatusCallback;";
    Runnable watch = () -> vm.call(vcn, "registerVcnStatusCallback",
        "(Landroid/os/ParcelUuid;Ljava/util/concurrent/Executor;" + statusType + ")V", group, executor, status);
    watch.run();
    rejects(IllegalStateException.class, watch);
    expect(List.of(), results);
    expect(1, work.size());
    vm.call(work.remove(0), "run", "()V");
    expect(List.of(0), results);
    vm.call(vcn, "unregisterVcnStatusCallback", "(" + statusType + ")V", status);
    watch.run();
    expect(1, work.size());
    vm.call(vcn, "unregisterVcnStatusCallback", "(" + statusType + ")V", status);
  }

  private static void guestClipboard(Vm vm, Obj app) {
    Object clipboard = vm.call(app, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "clipboard");
    expect(0, vm.call(clipboard, "hasPrimaryClip", "()Z"));
    Obj clip = (Obj) vm.callStatic("Landroid/content/ClipData;", "newPlainText", "(Ljava/lang/CharSequence;Ljava/lang/CharSequence;)Landroid/content/ClipData;", "label", "text");
    vm.call(clipboard, "setPrimaryClip", "(Landroid/content/ClipData;)V", clip);
    expect(clip, vm.call(clipboard, "getPrimaryClip", "()Landroid/content/ClipData;"));
    vm.call(clipboard, "clearPrimaryClip", "()V");
    expect(null, vm.call(clipboard, "getPrimaryClip", "()Landroid/content/ClipData;"));
  }

  private static void mixedPick(Vm vm, Obj app) {
    Obj host = GuestUri.parse("content://dev.apksim.files/0/a.txt");
    Obj device = GuestUri.parse("content://com.android.externalstorage.documents/document/primary%3Ab.txt");
    Intents answer = new Intents();
    answer.flags = 0x40 | 3; // persistable, read and write
    answer.data = GuestUri.of(host);
    answer.clip = (Obj) vm.callStatic(Clips.CLIP, "newRawUri", "(Ljava/lang/CharSequence;Landroid/net/Uri;)" + Clips.CLIP, "picked", host);
    vm.call(answer.clip, "addItem", "(" + Clips.ITEM + ")V", vm.construct(Clips.ITEM, "(Landroid/net/Uri;)V", device));
    Providers.of(vm).grant(answer);
    Object resolver = vm.call(app, "getContentResolver", "()" + Providers.RESOLVER);
    String take = "takePersistableUriPermission", signature = "(Landroid/net/Uri;I)V";
    vm.call(resolver, take, signature, device, 3);
    vm.call(resolver, take, signature, host, 1);
    rejects(SecurityException.class, () -> vm.call(resolver, take, signature, host, 2));
  }

  /** The fixture asks for :remote during provider startup. In one process its authority is known but unavailable. */
  private static void providerProcesses() throws Exception {
    Apk apk = Apk.read(java.nio.file.Path.of("testapks/process-fixture/process-fixture.apk"));
    String pkg = apk.manifest().packageName();
    Vm vm = new Vm(apk.files(), pkg);
    try (var threads = vm.threads) {
      vm.framework.manifest = apk.manifest();
      vm.framework.application(null);
      Object resolver = vm.call(vm.framework.app, "getContentResolver", "()" + Providers.RESOLVER);
      String call = "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Landroid/os/Bundle;)Landroid/os/Bundle;";
      expect(null, vm.call(resolver, "call", call, pkg + ".remote", "ask", "process", null));
      rejects(IllegalArgumentException.class, () -> vm.call(resolver, "call", call, pkg + ".unknown", "ask", "process", null));
      String acquire = "(Ljava/lang/String;)" + Providers.CLIENT;
      expect(null, vm.call(resolver, "acquireContentProviderClient", acquire, pkg + ".web"));
      expect(null, Providers.findLocal(vm, pkg + ".remote"));
      Obj response = (Obj) vm.call(resolver, "call", call, pkg + ".local", "ask", "process", null);
      expect(pkg, Extras.values(response).get("answer"));
    }
  }

  private static void broadcasts(Vm vm, Obj app) {
    List<Object> received = new ArrayList<>();
    Obj receiver = callback("onReceive", received);
    Obj filter = vm.allocate("Landroid/content/IntentFilter;");
    vm.call(filter, "<init>", "(Ljava/lang/String;)V", "event");
    vm.call(app, "registerReceiver", "(Landroid/content/BroadcastReceiver;Landroid/content/IntentFilter;)Landroid/content/Intent;",
        receiver, filter);
    Obj intent = vm.construct(Extras.INTENT);
    vm.call(intent, "<init>", "(Ljava/lang/String;)V", "event");
    vm.call(app, "sendBroadcast", "(Landroid/content/Intent;)V", intent);
    expect(0, received.size());
    vm.call(intent, "setAction", "(Ljava/lang/String;)Landroid/content/Intent;", "other");
    vm.call(app, "sendBroadcast", "(Landroid/content/Intent;)V", intent);
    vm.framework.tick();
    expect(1, received.size());
    expect("event", vm.call(received.get(0), "getAction", "()Ljava/lang/String;"));
    vm.call(app, "unregisterReceiver", "(Landroid/content/BroadcastReceiver;)V", receiver);
  }

  private static void channels(Vm vm) {
    Obj manager = vm.framework.context.instance("Landroid/app/NotificationManager;");
    Obj group = vm.allocate("Landroid/app/NotificationChannelGroup;");
    vm.call(group, "<init>", "(Ljava/lang/String;Ljava/lang/CharSequence;)V", "messages", "Messages");
    vm.call(manager, "createNotificationChannelGroups", "(Ljava/util/List;)V", List.of(group));
    Obj channel = vm.allocate("Landroid/app/NotificationChannel;");
    vm.call(channel, "<init>", "(Ljava/lang/String;Ljava/lang/CharSequence;I)V", "alerts", "Alerts", 3);
    vm.call(channel, "setGroup", "(Ljava/lang/String;)V", "messages");
    vm.call(channel, "setDescription", "(Ljava/lang/String;)V", "Important messages");
    vm.call(manager, "createNotificationChannels", "(Ljava/util/List;)V", List.of(channel));
    Obj known = (Obj) vm.call(manager, "getNotificationChannelGroup", "(Ljava/lang/String;)Landroid/app/NotificationChannelGroup;", "messages");
    expect(1, vm.call(vm.call(known, "getChannels", "()Ljava/util/List;"), "size", "()I"));
    expect(0, vm.call(vm.call(group, "getChannels", "()Ljava/util/List;"), "size", "()I"));
    vm.call(manager, "deleteNotificationChannelGroup", "(Ljava/lang/String;)V", "messages");
    expect(0, vm.call(vm.call(manager, "getNotificationChannels", "()Ljava/util/List;"), "size", "()I"));
  }

  private static void views(Vm vm, Object activity) {
    expect(0, vm.call(activity, "isInPictureInPictureMode", "()Z"));
    expect(true, vm.isInstance(vm.allocate("Landroid/widget/ArrayAdapter;"), "Landroid/widget/ListAdapter;"));
    Obj params = vm.allocate("Landroid/view/ViewGroup$LayoutParams;");
    vm.call(params, "<init>", "(II)V", 180, 80);
    Obj root = vm.allocate("Landroid/widget/FrameLayout;");
    Obj edit = vm.allocate("Landroid/widget/EditText;");
    for (Obj view : List.of(root, edit)) vm.call(view, "<init>", "(Landroid/content/Context;)V", activity);
    vm.call(edit, "setId", "(I)V", 42);
    vm.call(root, "addView", "(Landroid/view/View;)V", edit);
    vm.call(edit, "setTranslationX", "(F)V", Float.floatToRawIntBits(9));
    int[] location = new int[2];
    vm.call(edit, "getLocationOnScreen", "([I)V", location);
    expect(9, location[0]);
    vm.call(edit, "setTranslationX", "(F)V", 0);
    expect(null, vm.call(edit, "getHandler", "()Landroid/os/Handler;"));
    vm.call(activity, "setContentView", "(Landroid/view/View;Landroid/view/ViewGroup$LayoutParams;)V", root, params);
    // The content frame turns plain parameters into its own kind.
    Obj own = (Obj) vm.call(root, "getLayoutParams", "()Landroid/view/ViewGroup$LayoutParams;");
    expect("Landroid/widget/FrameLayout$LayoutParams;", own.type);
    expect(180, ((Lp) own.data).width);
    Object handler = vm.call(edit, "getHandler", "()Landroid/os/Handler;");
    expect(vm.framework.loopers.mainLooper(), vm.call(handler, "getLooper", "()Landroid/os/Looper;"));
    Obj saved = vm.construct("Landroid/util/SparseArray;");
    String text = "(Ljava/lang/CharSequence;)V", state = "(Landroid/util/SparseArray;)V";
    vm.call(edit, "setText", text, "before");
    vm.call(root, "saveHierarchyState", state, saved);
    vm.call(edit, "setText", text, "after");
    vm.call(root, "restoreHierarchyState", state, saved);
    expect("before", vm.call(vm.call(edit, "getText", "()Ljava/lang/CharSequence;"), "toString", "()Ljava/lang/String;"));
    vm.call(saved, "clear", "()V");
    vm.call(edit, "setSaveFromParentEnabled", "(Z)V", 0);
    vm.call(root, "saveHierarchyState", state, saved);
    expect(0, vm.call(saved, "size", "()I"));
  }

  /** With RTL support, relative padding wins over the padding of all sides. The platform fixture has the same without it. */
  private static void relativePadding(Vm vm, Obj app) {
    Layouts.Attributes set = new Layouts.Attributes();
    for (int[] a : new int[][] {{A.padding, 10}, {A.paddingStart, 50}, {A.paddingEnd, 40}})
      set.items.add(new Layouts.Attr(null, "", a[0], new Resources.Value(5, a[1] << 8), null)); // pixels
    Obj attrs = vm.allocate("Landroid/util/AttributeSet;"), view = vm.allocate("Landroid/view/View;");
    attrs.data = set;
    vm.call(view, "<init>", "(Landroid/content/Context;Landroid/util/AttributeSet;)V", app, attrs);
    expect(List.of(50, 10, 40, 10), List.of(vm.call(view, "getPaddingLeft", "()I"), vm.call(view, "getPaddingTop", "()I"),
        vm.call(view, "getPaddingRight", "()I"), vm.call(view, "getPaddingBottom", "()I")));
  }

  private static void weightedRow(Vm vm, Obj app) {
    Obj table = vm.allocate("Landroid/widget/TableLayout;"), row = vm.allocate("Landroid/widget/TableRow;");
    Obj first = vm.allocate("Landroid/widget/EditText;"), second = vm.allocate("Landroid/widget/EditText;");
    for (Obj view : List.of(table, row, first, second))
      vm.call(view, "<init>", "(Landroid/content/Context;)V", app);
    Obj attrs = vm.allocate("Landroid/util/AttributeSet;");
    attrs.data = new Layouts.Attributes();
    String generate = "(Landroid/util/AttributeSet;)Landroid/view/ViewGroup$LayoutParams;";
    Obj rowParams = (Obj) vm.call(table, "generateLayoutParams", generate, attrs);
    expect("Landroid/widget/TableLayout$LayoutParams;", rowParams.type);
    expect("Landroid/widget/TableRow$LayoutParams;", ((Obj) vm.call(row, "generateLayoutParams", generate, attrs)).type);
    vm.call(table, "addView", "(Landroid/view/View;Landroid/view/ViewGroup$LayoutParams;)V", row, rowParams);
    for (Obj field : List.of(first, second)) {
      Obj params = vm.allocate("Landroid/widget/TableRow$LayoutParams;");
      vm.call(params, "<init>", "(IIF)V", 0, -2, Float.floatToRawIntBits(1f));
      vm.call(params, "setMargins", "(IIII)V", 8, 0, 8, 0);
      vm.call(row, "addView", "(Landroid/view/View;Landroid/view/ViewGroup$LayoutParams;)V", field, params);
    }
    for (int width : new int[]{822, 400}) {
      vm.call(table, "measure", "(II)V", width | 1 << 30, 300 | 1 << 30);
      vm.call(table, "layout", "(IIII)V", 0, 0, width, 300);
      expect(width, vm.call(row, "getWidth", "()I"));
      expect(8, vm.call(first, "getLeft", "()I"));
      expect(width / 2 + 8, vm.call(second, "getLeft", "()I"));
      for (Obj field : List.of(first, second)) expect(width / 2 - 16, vm.call(field, "getWidth", "()I"));
    }
  }

  private static Layouts.Tag tag(String type, Layouts.Tag... children) {
    return new Layouts.Tag(type, new Layouts.Attributes(), List.of(children));
  }

  private static void attr(Layouts.Tag tag, String key, int type, int value, String literal) {
    tag.attrs().items.add(new Layouts.Attr(null, key, 0, new Resources.Value(type, value), literal));
  }

  private static void vectors(Vm vm) {
    Layouts.Tag clip = tag("clip-path"), fill = tag("path"), sibling = tag("path");
    attr(clip, "pathData", 3, 0, "M0 0H2V4H0Z");
    attr(fill, "pathData", 3, 0, "M0 0H4V4H0Z");
    attr(fill, "fillColor", 28, 0xff0000ff, null);
    attr(sibling, "pathData", 3, 0, "M0 0H2V2H0Z");
    attr(sibling, "fillColor", 28, 0xffff0000, null);
    Layouts.Tag inner = tag("group", clip, fill), outer = tag("group", inner);
    attr(inner, "scaleX", 16, 2, null);
    attr(outer, "translateX", 16, 4, null);
    Layouts.Tag vector = tag("vector", outer, sibling);
    attr(vector, "width", 16, 12, null);
    attr(vector, "height", 16, 4, null);
    attr(vector, "viewportWidth", 16, 12, null);
    attr(vector, "viewportHeight", 16, 4, null);
    Obj peer = Drawables.vector(vm, 0, vector);
    var image = GuestCanvas.buffer(12, 4);
    var g = image.createGraphics();
    try { Drawables.render(vm, peer, g, 0, 0, 12, 4, null); }
    finally { g.dispose(); }
    expect(0xffff0000, image.getRGB(1, 1));
    expect(0, image.getRGB(3, 1));
    expect(0xff0000ff, image.getRGB(7, 1));
    expect(0, image.getRGB(8, 1));
    image.flush();
  }

  private static void dialogs(Vm vm, Obj activity) {
    String type = "Landroid/app/Dialog;";
    Obj first = vm.allocate(type), second = vm.allocate(type);
    vm.call(first, "<init>", "(Landroid/content/Context;)V", activity);
    vm.call(second, "<init>", "(Landroid/content/Context;)V", activity);
    vm.call(first, "show", "()V");
    Object saved = vm.call(first, "onSaveInstanceState", "()Landroid/os/Bundle;");
    vm.call(second, "show", "()V");
    Win top = vm.framework.windows.top();
    vm.call(first, "hide", "()V");
    expect(top, vm.framework.windows.top());
    expect(0, vm.call(first, "isShowing", "()Z"));
    vm.call(first, "onRestoreInstanceState", "(Landroid/os/Bundle;)V", saved);
    expect(1, vm.call(first, "isShowing", "()Z"));
    // Shown again, it keeps its place: a window is ordered when it is added, not when its view turns visible.
    expect(top, vm.framework.windows.top());
    vm.call(first, "dismiss", "()V");
    expect(top, vm.framework.windows.top());
    vm.call(second, "dismiss", "()V");
    expect(activity, vm.framework.windows.top().phone.context);
  }

  private static void platformTable() {
    for (String newline : List.of("\n", "\r\n")) {
      Hierarchy.Lines types = new Hierarchy.Lines(java.nio.ByteBuffer.wrap(("android/graphics/Rect|f|java/lang/Object|android/os/Parcelable|" + newline
          + "android/graphics/PorterDuff$Mode|fe|java/lang/Enum||CLEAR,OVERLAY" + newline
          + "android/graphics/Point|f|java/lang/Object||").getBytes(java.nio.charset.StandardCharsets.ISO_8859_1)));
      expect("f|java/lang/Object|android/os/Parcelable|", types.line("Landroid/graphics/Rect;"));
      expect("fe|java/lang/Enum||CLEAR,OVERLAY", types.line("Landroid/graphics/PorterDuff$Mode;"));
      expect("f|java/lang/Object||", types.line("Landroid/graphics/Point;"));
      for (String none : List.of("Landroid/graphics/Poin;", "Landroid/graphics/PointF;", "Landroid/graphics/PorterDuff;", "[I", "L;"))
        expect(null, types.line(none));
    }
    expect(0, Hierarchy.type("Landroid/graphics/Rect;").constants().length);
    String[] modes = Hierarchy.type("Landroid/graphics/PorterDuff$Mode;").constants();
    expect("OVERLAY", modes[modes.length - 1]);
  }

  private static void viewContent() throws Exception {
    // Mac viewer command and gating rules (tested on every OS, including headless Linux).
    expect(List.of("/usr/bin/open", "/tmp/a.png"), Launches.viewerCommand("front", "/tmp/a.png"));
    expect(List.of("/usr/bin/open", "-g", "/tmp/a.png"), Launches.viewerCommand("canvas", "/tmp/a.png"));
    expect(List.of("/usr/bin/open", "-g", "/tmp/a.png"), Launches.viewerCommand("background", "/tmp/a.png"));
    expect(true, Launches.shouldOpenViewer(true, false, false, false));
    expect(false, Launches.shouldOpenViewer(false, false, false, false));
    expect(false, Launches.shouldOpenViewer(true, true, false, false));
    expect(false, Launches.shouldOpenViewer(true, false, true, false));
    expect(false, Launches.shouldOpenViewer(true, false, false, true));

    Apk baseApk = Apk.read(java.nio.file.Path.of("testapks/back-fixture/back-fixture.apk"));
    dev.apksim.ArtManifest manifest = baseApk.manifest();
    String pkg = manifest.packageName();

    Vm vm = new Vm(baseApk.files(), pkg);
    vm.framework.manifest = manifest;
    vm.framework.launch("Landroid/app/Activity;");
    manifest.startTag("provider", Map.of("android:name", pkg + ".SharedProvider", "android:authorities", pkg + ".shared"));
    manifest.endTag("provider");
    Obj activity = (Obj) vm.framework.stack.element().activity;
    Obj app = vm.allocate("Landroid/app/Application;");
    vm.framework.app = app;

    Map<String, String> mimeBySegment = new HashMap<>();
    mimeBySegment.put("photo.command", "image/png");
    mimeBySegment.put("..", "image/png");
    mimeBySegment.put(".png", "image/png");
    mimeBySegment.put("pic.PNG", "IMAGE/PNG");
    mimeBySegment.put("pic.jpeg", "image/jpeg");
    mimeBySegment.put("pic.jpg", "image/jpg");
    mimeBySegment.put("anim.gif", "image/gif");
    mimeBySegment.put("pic.webp", "image/webp");
    mimeBySegment.put("doc.exe", "application/pdf");
    mimeBySegment.put("note.txt", "text/plain");
    mimeBySegment.put("clip.mp4", "video/mp4");
    mimeBySegment.put("missing.png", "image/png");

    java.nio.file.Path providerDir = java.nio.file.Files.createTempDirectory("apksim-view-test-").toRealPath();
    int[] version = {1};
    Obj provider = new Obj("Ljava/lang/Object;");
    provider.data = new Dynamic.Target() {
      @Override public boolean matches(String key) { return key.startsWith("getType(") || key.startsWith("openAssetFile("); }
      @Override public Object call(Vm guest, String key, Object[] words) {
        GuestUri uri = GuestUri.of(words[1]);
        List<String> segs = uri.segments();
        String last = segs.isEmpty() ? "" : segs.get(segs.size() - 1);
        if (key.startsWith("getType(")) {
          if ("no-type".equals(last)) throw new Vm.Thrown(new UnsupportedOperationException("as the template's getType"));
          if (last.isEmpty()) return "image/png";
          return mimeBySegment.getOrDefault(last, "application/octet-stream");
        }
        if ("missing.png".equals(last)) throw new Vm.Thrown(new java.io.FileNotFoundException("gone"));
        String payload = "v" + version[0] + ":" + uri;
        try {
          java.nio.file.Path hostFile = providerDir.resolve("view-" + java.util.UUID.nameUUIDFromBytes(uri.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8)));
          java.nio.file.Files.writeString(hostFile, payload, java.nio.charset.StandardCharsets.UTF_8);
          return Descriptors.asset(Descriptors.openHostFile(guest, hostFile, Descriptors.READ), 0, -1);
        } catch (java.io.IOException e) {
          throw new java.io.UncheckedIOException(e);
        }
      }
    };
    Providers.of(vm).running.put(pkg + ".SharedProvider", provider);
    String auth = "content://" + pkg + ".shared";

    java.util.function.BiFunction<String, String, Obj> viewIntent = (uri, type) -> {
      Obj i = vm.construct(Intents.TYPE, "(Ljava/lang/String;)V", "android.intent.action.VIEW");
      if (type == null) vm.call(i, "setData", "(Landroid/net/Uri;)" + Intents.TYPE, GuestUri.parse(uri));
      else vm.call(i, "setDataAndType", "(Landroid/net/Uri;Ljava/lang/String;)" + Intents.TYPE, GuestUri.parse(uri), type);
      return i;
    };

    java.io.PrintStream prevErr = System.err;
    java.io.ByteArrayOutputStream buf = new java.io.ByteArrayOutputStream();
    try (var workers = vm.threads;
         java.io.PrintStream capture = new java.io.PrintStream(buf, true, java.nio.charset.StandardCharsets.UTF_8)) {
      System.setErr(capture);

      // Throwing provider: ContentResolver.getType returns null, PackageManager resolution does not crash, startActivity throws ActivityNotFoundException.
      Object resolver = vm.call(app, "getContentResolver", "()" + Providers.RESOLVER);
      expect(null, vm.call(resolver, "getType", "(Landroid/net/Uri;)Ljava/lang/String;", GuestUri.parse(auth + "/no-type")));
      Object pm = vm.call(app, "getPackageManager", "()" + Packages.PM);
      Obj throwingWildcard = viewIntent.apply(auth + "/no-type", "image/*");
      Obj throwingNoType = viewIntent.apply(auth + "/no-type", null);
      expect(List.of(), vm.call(pm, "queryIntentActivities", "(" + Intents.TYPE + "I)Ljava/util/List;", throwingNoType, 0));
      expect(null, vm.call(pm, "resolveActivity", "(" + Intents.TYPE + "I)Landroid/content/pm/ResolveInfo;", throwingNoType, 0));
      for (Obj bad : List.of(throwingWildcard, throwingNoType,
          viewIntent.apply(auth + "/note.txt", "text/plain"),
          viewIntent.apply(auth + "/note.txt", "image/*"),
          viewIntent.apply(auth + "/clip.mp4", "video/mp4"),
          viewIntent.apply(auth + "/clip.mp4", null),
          viewIntent.apply(auth + "/missing.png", "image/png"),
          viewIntent.apply("file:///tmp/photo.png", "image/png"))) {
        try {
          Launches.start(vm, activity, bad, -1);
          throw new AssertionError("expected ActivityNotFoundException for " + bad);
        } catch (Vm.Thrown e) {
          expect(true, vm.isInstance(e.value, "Landroid/content/ActivityNotFoundException;"));
        }
      }
      // Explicit package or component targeting something absent stays unhandled.
      Obj explicitPkg = viewIntent.apply(auth + "/one/photo.command", "image/png");
      Intents.of(explicitPkg).packageName = "other.pkg";
      try {
        Launches.start(vm, activity, explicitPkg, -1);
        throw new AssertionError("expected ActivityNotFoundException for explicit package");
      } catch (Vm.Thrown e) {
        expect(true, vm.isInstance(e.value, "Landroid/content/ActivityNotFoundException;"));
      }
      expect(false, buf.toString(java.nio.charset.StandardCharsets.UTF_8).contains("[apksim] viewed:"));

      // Supported types: PNG (wildcard, uppercase, null, leading dots, duplicate basename), JPEG, JPG, GIF, WebP, PDF.
      String[][] cases = {
          {auth + "/one/photo.command", "image/*", "image/png", "/photo.command.png"},
          {auth + "/two/photo.command", "image/*", "image/png", "/photo.command.png"},
          {auth + "/..", "image/*", "image/png", "/shared.png"},
          {auth + "/.png", "image/*", "image/png", "/png.png"},
          {auth, "image/*", "image/png", "/shared.png"},
          {auth + "/pic.PNG", null, "IMAGE/PNG", "/pic.PNG"},
          {auth + "/pic.jpeg", "image/*", "image/jpeg", "/pic.jpeg.jpg"},
          {auth + "/pic.jpg", "image/*", "image/jpg", "/pic.jpg"},
          {auth + "/anim.gif", "image/gif", "image/gif", "/anim.gif"},
          {auth + "/pic.webp", "image/*", "image/webp", "/pic.webp"},
          {auth + "/doc.exe", "application/pdf", "application/pdf", "/doc.exe.pdf"},
          {auth + "/doc.exe", null, "application/pdf", "/doc.exe.pdf"},
      };
      Map<String, String> pathsByUri = new HashMap<>();
      for (String[] c : cases) {
        buf.reset();
        Launches.start(vm, activity, viewIntent.apply(c[0], c[1]), -1);
        String line = buf.toString(java.nio.charset.StandardCharsets.UTF_8).trim();
        String prefix = "[apksim] viewed: " + c[2] + " ";
        if (!line.startsWith(prefix)) throw new AssertionError("expected " + prefix + ", got " + line);
        String path = line.substring(prefix.length());
        String expectedName = c[3].startsWith("/") ? c[3].substring(1) : c[3];
        if (!expectedName.equals(java.nio.file.Path.of(path).getFileName().toString()))
          throw new AssertionError("expected filename " + expectedName + ", got " + path);
        expect("v1:" + c[0], java.nio.file.Files.readString(java.nio.file.Path.of(path)));
        pathsByUri.put(c[0], path);
      }
      if (pathsByUri.get(auth + "/one/photo.command").equals(pathsByUri.get(auth + "/two/photo.command")))
        throw new AssertionError("two URIs with the same basename shared a folder");

      // Re-viewing the same URI replaces its copy at the same path.
      version[0] = 2;
      buf.reset();
      Launches.start(vm, activity, viewIntent.apply(auth + "/one/photo.command", "image/*"), -1);
      String updated = buf.toString(java.nio.charset.StandardCharsets.UTF_8).trim().substring("[apksim] viewed: image/png ".length());
      expect(pathsByUri.get(auth + "/one/photo.command"), updated);
      expect("v2:" + auth + "/one/photo.command", java.nio.file.Files.readString(java.nio.file.Path.of(updated)));

      // Sibling: ACTION_CHOOSER wrapping supported VIEW opens it; wrapping unsupported VIEW logs no viewed: and stays chooser-handled.
      buf.reset();
      Obj chooserOk = (Obj) vm.callStatic(Intents.TYPE, "createChooser", "(" + Intents.TYPE + "Ljava/lang/CharSequence;)" + Intents.TYPE,
          viewIntent.apply(auth + "/pic.webp", "image/*"), "Open with");
      Launches.start(vm, activity, chooserOk, -1);
      if (!buf.toString(java.nio.charset.StandardCharsets.UTF_8).contains("[apksim] viewed: image/webp "))
        throw new AssertionError("chooser did not view picture: " + buf.toString(java.nio.charset.StandardCharsets.UTF_8));
      buf.reset();
      Obj chooserBad = (Obj) vm.callStatic(Intents.TYPE, "createChooser", "(" + Intents.TYPE + "Ljava/lang/CharSequence;)" + Intents.TYPE,
          viewIntent.apply(auth + "/note.txt", "text/plain"), "Open with");
      Launches.start(vm, activity, chooserBad, -1);
      String badOut = buf.toString(java.nio.charset.StandardCharsets.UTF_8);
      if (badOut.contains("[apksim] viewed:") || !badOut.contains("no app to choose from"))
        throw new AssertionError("unexpected chooser output for unsupported type: " + badOut);

      // Sibling: startActivityForResult views the file and posts RESULT_CANCELED to the caller.
      buf.reset();
      Launches.start(vm, activity, viewIntent.apply(auth + "/doc.exe", "application/pdf"), 77);
      if (!buf.toString(java.nio.charset.StandardCharsets.UTF_8).contains("[apksim] viewed: application/pdf "))
        throw new AssertionError("startActivityForResult did not view PDF");
      vm.framework.tick(); // delivers posted RESULT_CANCELED cleanly without error

      // App's own activity wins over host viewer for a supported type (application/pdf).
      manifest.startTag("activity", Map.of("android:name", pkg + ".OwnViewer", "android:exported", "true"));
      manifest.startTag("intent-filter", Map.of());
      manifest.startTag("action", Map.of("android:name", "android.intent.action.VIEW"));
      manifest.endTag("action");
      manifest.startTag("category", Map.of("android:name", "android.intent.category.DEFAULT"));
      manifest.endTag("category");
      manifest.startTag("data", Map.of("android:scheme", "content", "android:mimeType", "application/pdf"));
      manifest.endTag("data");
      manifest.endTag("intent-filter");
      manifest.endTag("activity");
      buf.reset();
      int pendingBefore = vm.framework.pending.size();
      Launches.start(vm, activity, viewIntent.apply(auth + "/doc.exe", "application/pdf"), -1);
      expect(pendingBefore + 1, vm.framework.pending.size());
      expect(false, buf.toString(java.nio.charset.StandardCharsets.UTF_8).contains("[apksim] viewed:"));
    } finally {
      System.setErr(prevErr);
      try (var stream = java.nio.file.Files.walk(providerDir)) {
        for (java.nio.file.Path p : stream.sorted(java.util.Comparator.reverseOrder()).toList()) java.nio.file.Files.deleteIfExists(p);
      }
    }
  }

  public static void main(String[] args) throws Exception {
    platformTable();
    providerProcesses();
    viewContent();
    Vm vm = new Vm(List.of(), "fixture");
    vm.framework.launch("Landroid/app/Activity;");
    Obj app = vm.allocate("Landroid/app/Application;");
    dialogs(vm, (Obj) vm.framework.stack.element().activity);
    preferences(vm, app);
    disabledAutofill(vm, app);
    guestDevices(vm, app);
    guestClipboard(vm, app);
    mixedPick(vm, app);
    broadcasts(vm, app);
    channels(vm);
    weightedRow(vm, app);
    relativePadding(vm, app);
    vectors(vm);
    views(vm, vm.framework.stack.element().activity);
    String flags = "Landroid/content/pm/PackageManager$PackageInfoFlags;";
    Object value = vm.callStatic(flags, "of", "(J)" + flags, 1L << 38);
    expect(1L << 38, vm.call(value, "getValue", "()J"));
    Object pm = vm.call(app, "getPackageManager", "()" + Packages.PM);
    byte[] digest = new byte[32];
    expect(0, vm.call(pm, "hasSigningCertificate", "(Ljava/lang/String;[BI)Z", "fixture", digest, 1));
    rejects(IllegalArgumentException.class, () -> vm.call(pm, "hasSigningCertificate", "(Ljava/lang/String;[BI)Z", "fixture", digest, -1));
    rejects(IllegalArgumentException.class, () -> vm.call(pm, "hasSigningCertificate", "(I[BI)Z", 10000, digest, 2));
    String strict = "Landroid/os/StrictMode;", policy = "Landroid/os/StrictMode$ThreadPolicy;";
    Object saved = vm.callStatic(strict, "allowThreadDiskWrites", "()" + policy);
    vm.callStatic(strict, "setThreadPolicy", "(" + policy + ")V", saved);
    expect(saved, vm.callStatic(strict, "getThreadPolicy", "()" + policy));
    System.out.println("FrameworkCompatibilityTest passed");
  }
}
