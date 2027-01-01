package dev.apksim.art;

import dev.apksim.dex.DexFile;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.stream.IntStream;

/** Small startup paths used by Flutter and AndroidX lifecycle in release APKs. */
public final class StartupApiTest {
  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  /** The manager keeps what the app posts once the user allows it. */
  private static void notifications() throws Exception {
    Apk apk = Apk.read(Path.of("testapks/platform-fixture/platform-fixture.apk"));
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.framework.manifest = apk.manifest();
    Object app = vm.allocate("Landroid/content/Context;"), manager = vm.call(app, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "notification");
    for (String id : new String[]{"news", "quiet"}) {
      Object channel = vm.construct("Landroid/app/NotificationChannel;", "(Ljava/lang/String;Ljava/lang/CharSequence;I)V", id, id, 3);
      vm.call(manager, "createNotificationChannel", "(Landroid/app/NotificationChannel;)V", channel);
    }
    vm.framework.context.permissions.answer(List.of(AndroidContext.NOTIFY), true);
    String pkg = "|" + apk.manifest().packageName();
    // Id, tag, title, ongoing, clearable, group, key; then the count without 7, without its channel, and the channels.
    expect("7nullsevenfalsetruefalse0" + pkg + "|7|null|uid 7ttaggedfalsetruetrue0" + pkg + "|7|t|uid 101",
        vm.callStatic("Ldev/apksim/platformfixture/Notices;", "posts", "(Landroid/content/Context;)Ljava/lang/String;", app));
  }

  private static void packageManager() throws Exception {
    Apk apk = Apk.read(Path.of("testapks/manifest-fixture/manifest-fixture.apk"));
    String pkg = apk.manifest().packageName();
    Vm vm = new Vm(apk.files(), pkg);
    vm.framework.manifest = apk.manifest();
    Object notifications = vm.call(vm.allocate("Landroid/content/Context;"), "getSystemService",
        "(Ljava/lang/String;)Ljava/lang/Object;", "notification");
    expect(0, vm.call(notifications, "areNotificationsEnabled", "()Z"));
    Object channel = vm.allocate("Landroid/app/NotificationChannel;");
    vm.call(channel, "<init>", "(Ljava/lang/String;Ljava/lang/CharSequence;I)V", "timer", "Timer", 3);
    vm.call(notifications, "createNotificationChannel", "(Landroid/app/NotificationChannel;)V", channel);
    String read = "(Ljava/lang/String;)Landroid/app/NotificationChannel;";
    expect(1, vm.call(channel, "equals", "(Ljava/lang/Object;)Z", vm.call(notifications, "getNotificationChannel", read, "timer")));
    vm.call(notifications, "deleteNotificationChannel", "(Ljava/lang/String;)V", "timer");
    expect(null, vm.call(notifications, "getNotificationChannel", read, "timer"));
    Object pm = vm.allocate("Landroid/content/pm/PackageManager;");
    Object alias = vm.allocate("Landroid/content/ComponentName;");
    String ctor = "(Ljava/lang/String;Ljava/lang/String;)V";
    vm.call(alias, "<init>", ctor, pkg, pkg + ".Alias");
    String activity = "(Landroid/content/ComponentName;I)Landroid/content/pm/ActivityInfo;";
    String service = "(Landroid/content/ComponentName;I)Landroid/content/pm/ServiceInfo;";
    String setEnabled = "(Landroid/content/ComponentName;II)V";
    vm.call(pm, "setComponentEnabledSetting", setEnabled, alias, 2, 1);
    expect(2, vm.call(pm, "getComponentEnabledSetting", "(Landroid/content/ComponentName;)I", alias));
    try {
      vm.call(pm, "getActivityInfo", activity, alias, 0);
      throw new AssertionError("disabled component found");
    } catch (Vm.Thrown e) {
      expect("Landroid/content/pm/PackageManager$NameNotFoundException;", ((Vm.Obj) e.value).type);
    }
    Vm.Obj disabled = (Vm.Obj) vm.call(pm, "getActivityInfo", activity, alias, 0x200);
    expect(0, Beans.value(disabled, "enabled", "Z"));
    vm.call(pm, "setComponentEnabledSetting", setEnabled, alias, 0, 1);
    Vm.Obj info = (Vm.Obj) vm.call(pm, "getActivityInfo", activity, alias, 0);
    expect(null, Beans.value(info, "metaData", Extras.BUNDLE));
    for (int i = 0; i < 2; i++) {
      info = (Vm.Obj) vm.call(pm, "getActivityInfo", activity, alias, 128);
      Object bundle = Beans.value(info, "metaData", Extras.BUNDLE);
      expect("yes", vm.call(bundle, "getString", "(Ljava/lang/String;)Ljava/lang/String;", pkg + ".alias"));
      expect("fallback", vm.call(bundle, "getString", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;",
          "missing", "fallback"));
      vm.call(bundle, "putString", "(Ljava/lang/String;Ljava/lang/String;)V", pkg + ".alias", "changed");
    }
    info = (Vm.Obj) vm.call(pm, "getApplicationInfo", "(Ljava/lang/String;I)Landroid/content/pm/ApplicationInfo;", pkg, 128);
    expect(1, vm.call(Beans.value(info, "metaData", Extras.BUNDLE), "getBoolean", "(Ljava/lang/String;)Z", pkg + ".flag"));
    String configType = "Landroid/content/res/Configuration;";
    Object config = vm.allocate(configType);
    vm.call(config, "<init>", "()V");
    Object context = vm.allocate("Landroid/content/Context;");
    Object displays = vm.call(context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "display");
    Object display = vm.call(displays, "getDisplay", "(I)Landroid/view/Display;", 0);
    expect(Float.floatToIntBits(120f), vm.call(display, "getRefreshRate", "()F"));
    expect(null, vm.call(displays, "getDisplay", "(I)Landroid/view/Display;", 1));
    Object scoped = vm.call(context, "createConfigurationContext",
        "(" + configType + ")Landroid/content/Context;", config);
    Object wrapper = vm.allocate("Landroid/content/ContextWrapper;");
    vm.call(wrapper, "<init>", "(Landroid/content/Context;)V", scoped);
    expect(scoped, vm.call(wrapper, "getBaseContext", "()Landroid/content/Context;"));
    Object resources = vm.call(wrapper, "getResources", "()Landroid/content/res/Resources;");
    expect(vm.call(scoped, "getResources", "()Landroid/content/res/Resources;"), resources);
    Object current = vm.call(resources, "getConfiguration", "()" + configType);
    Object snapshot = vm.allocate(configType);
    vm.call(snapshot, "<init>", "(" + configType + ")V", current);
    expect(1, vm.call(snapshot, "equals", "(" + configType + ")Z", current));
    expect(0, vm.call(snapshot, "equals", "(" + configType + ")Z", config));
    Object component = vm.allocate("Landroid/content/ComponentName;");
    vm.call(component, "<init>", ctor, pkg, pkg + ".MainService");
    expect("Landroid/content/pm/ServiceInfo;", ((Vm.Obj) vm.call(pm, "getServiceInfo", service, component, 0)).type);
    try {
      vm.call(pm, "getServiceInfo", service, alias, 0);
      throw new AssertionError("activity returned as service");
    } catch (Vm.Thrown expected) {
      expect("Landroid/content/pm/PackageManager$NameNotFoundException;", ((Vm.Obj) expected.value).type);
    }
    try { // a DEX file without a manifest has the platform's permissions alone
      vm.framework.manifest = null;
      vm.call(pm, "getPermissionInfo", "(Ljava/lang/String;I)Landroid/content/pm/PermissionInfo;", "none", 0);
      throw new AssertionError("unknown permission found");
    } catch (Vm.Thrown expected) {
      expect("Landroid/content/pm/PackageManager$NameNotFoundException;", ((Vm.Obj) expected.value).type);
    }
  }

  private static void clockApis(Vm vm) {
    Object context = vm.allocate("Landroid/content/Context;");
    Object path = vm.call(context, "getDatabasePath", "(Ljava/lang/String;)Ljava/io/File;", "example.db");
    expect("/data/user/0/fixture/databases/example.db", vm.call(path, "getPath", "()Ljava/lang/String;"));
    Object output = vm.allocate("Ljava/io/FileOutputStream;");
    vm.call(output, "<init>", "(Ljava/io/File;)V", path);
    Object channel = vm.call(output, "getChannel", "()Ljava/nio/channels/FileChannel;");
    Object lock = vm.call(channel, "lock", "()Ljava/nio/channels/FileLock;");
    expect(1, vm.call(lock, "isValid", "()Z"));
    try {
      vm.call(channel, "tryLock", "()Ljava/nio/channels/FileLock;");
      throw new AssertionError("double locking");
    } catch (Vm.Thrown e) {
      expect(true, e.value instanceof java.nio.channels.OverlappingFileLockException);
    }
    vm.call(channel, "close", "()V");
    expect(0, vm.call(lock, "isValid", "()Z"));
    Object clock = vm.allocate("Landroid/widget/TextClock;");
    vm.call(clock, "<init>", "(Landroid/content/Context;)V", context);
    vm.call(clock, "setTimeZone", "(Ljava/lang/String;)V", "GMT");
    vm.call(clock, "setFormat24Hour", "(Ljava/lang/CharSequence;)V", "HH:mm:ss");
    vm.call(clock, "setFormat12Hour", "(Ljava/lang/CharSequence;)V", "HH:mm:ss");
    expect("GMT", vm.call(clock, "getTimeZone", "()Ljava/lang/String;"));
    expect(true, vm.call(clock, "getText", "()Ljava/lang/CharSequence;").toString().matches("[0-9]{2}:[0-9]{2}:[0-9]{2}"));
    Object manager = vm.call(context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "shortcut");
    final String SHORTCUT = "Landroid/content/pm/ShortcutInfo";
    Object builder = vm.allocate(SHORTCUT + "$Builder;");
    vm.call(builder, "<init>", "(Landroid/content/Context;Ljava/lang/String;)V", context, "timer");
    vm.call(builder, "setShortLabel", "(Ljava/lang/CharSequence;)" + SHORTCUT + "$Builder;", "Timer");
    Object intent = vm.construct(Extras.INTENT);
    vm.call(intent, "<init>", "(Ljava/lang/String;)V", "create");
    vm.call(builder, "setIntent", "(" + Extras.INTENT + ")" + SHORTCUT + "$Builder;", intent);
    Object shortcut = vm.call(builder, "build", "()" + SHORTCUT + ";");
    expect(1, vm.call(manager, "setDynamicShortcuts", "(Ljava/util/List;)Z", List.of(shortcut)));
    Object kept = vm.call(vm.call(manager, "getDynamicShortcuts", "()Ljava/util/List;"), "get", "(I)Ljava/lang/Object;", 0);
    expect("timer", vm.call(kept, "getId", "()Ljava/lang/String;"));
    expect(1, vm.call(kept, "isDynamic", "()Z"));
    expect("Timer", vm.call(shortcut, "getShortLabel", "()Ljava/lang/CharSequence;"));
  }

  private static void startup(Vm vm) {
    String log = "Landroid/util/Log;", trace = "(Ljava/lang/Throwable;)Ljava/lang/String;";
    expect("", vm.callStatic(log, "getStackTraceString", trace, (Object) null));
    expect("", vm.callStatic(log, "getStackTraceString", trace, new Exception(new java.net.UnknownHostException())));
    Object cause = vm.allocate("Ljava/lang/IllegalArgumentException;");
    vm.call(cause, "<init>", "(Ljava/lang/String;)V", "startup failure");
    String detail = (String) vm.callStatic(log, "getStackTraceString", trace, cause);
    expect(true, detail.contains("IllegalArgumentException: startup failure"));

    Object context = vm.allocate("Landroid/content/Context;");
    Object prefs = vm.call(context, "getSharedPreferences", "(Ljava/lang/String;I)Landroid/content/SharedPreferences;", "sample", 0);
    String editor = "Landroid/content/SharedPreferences$Editor;";
    Object changes = vm.call(prefs, "edit", "()" + editor);
    vm.call(changes, "putBoolean", "(Ljava/lang/String;Z)" + editor, "flag", 1);
    vm.call(changes, "apply", "()V");
    java.util.Map<?, ?> snapshot = (java.util.Map<?, ?>) vm.call(prefs, "getAll", "()Ljava/util/Map;");
    expect(Boolean.TRUE, snapshot.get("flag"));
    snapshot.clear();
    expect(1, vm.call(prefs, "getBoolean", "(Ljava/lang/String;Z)Z", "flag", 0));
    Object local = vm.call(context, "createPackageContext", "(Ljava/lang/String;I)Landroid/content/Context;", "fixture", 0);
    expect("fixture", vm.call(local, "getPackageName", "()Ljava/lang/String;"));
    Object manager = vm.call(local, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "activity");
    Vm.Obj info = vm.construct("Landroid/app/ActivityManager$MemoryInfo;");
    vm.call(manager, "getMemoryInfo", "(Landroid/app/ActivityManager$MemoryInfo;)V", info);
    expect(7600L << 20, info.fields.get("totalMem"));
    expect(true, (long) info.fields.get("availMem") > (long) info.fields.get("freeMem"));
    Object intent = vm.construct(Extras.INTENT);
    String read = "(Ljava/lang/String;)Ljava/io/Serializable;";
    expect(null, vm.call(intent, "getSerializableExtra", read, "args"));
    vm.call(intent, "putExtra", "(Ljava/lang/String;Ljava/io/Serializable;)Landroid/content/Intent;", "args", "mode");
    expect("mode", vm.call(intent, "getSerializableExtra", read, "args"));

    java.nio.ByteBuffer message = java.nio.ByteBuffer.allocateDirect(16);
    expect(message, Core.invoke(vm, "Ljava/nio/ByteBuffer;", "limit", "(I)Ljava/nio/Buffer;",
        new String[] {"I"}, message, new Object[] {4}));
    expect(4, message.limit());
    Vm.Obj stream = new Vm.Obj("Ljava/io/ByteArrayOutputStream;");
    Core.invoke(vm, "Ljava/io/ByteArrayOutputStream;", "<init>", "()V", new String[0], stream, new Object[0]);
    Core.invoke(vm, "Ljava/io/ByteArrayOutputStream;", "write", "(I)V", new String[] {"I"}, stream, new Object[] {7});
    expect(1, vm.call(stream, "size", "()I"));
    expect((byte) 7, ((byte[]) vm.call(stream, "toByteArray", "()[B"))[0]);

    Object text = vm.construct(GuestText.BUILDER);
    vm.call(text, "append", "(Ljava/lang/CharSequence;)" + GuestText.BUILDER, "hello");
    vm.callStatic(GuestText.SELECTION, "setSelection", "(Landroid/text/Spannable;I)V", text, 5);
    vm.call(text, "delete", "(II)" + GuestText.BUILDER, 1, 3);
    expect(3, vm.callStatic(GuestText.SELECTION, "getSelectionStart", "(Ljava/lang/CharSequence;)I", text));
    vm.callStatic(GuestText.INPUT, "setComposingSpans", "(Landroid/text/Spannable;)V", text);
    expect(3, vm.callStatic(GuestText.INPUT, "getComposingSpanEnd", "(Landroid/text/Spannable;)I", text));
    vm.callStatic(GuestText.INPUT, "removeComposingSpans", "(Landroid/text/Spannable;)V", text);
    expect(-1, vm.callStatic(GuestText.INPUT, "getComposingSpanEnd", "(Landroid/text/Spannable;)I", text));

    Object sparse = vm.construct("Landroid/util/LongSparseArray;");
    vm.call(sparse, "append", "(JLjava/lang/Object;)V", 1L << 40, "later");
    vm.call(sparse, "put", "(JLjava/lang/Object;)V", -1L, "first");
    expect(-1L, vm.call(sparse, "keyAt", "(I)J", 0));
    expect("later", vm.call(sparse, "get", "(J)Ljava/lang/Object;", 1L << 40));
    vm.call(sparse, "delete", "(J)V", -1L);
    expect(1, vm.call(sparse, "size", "()I"));
    Object json = vm.construct("Lorg/json/JSONObject;");
    vm.call(json, "put", "(Ljava/lang/String;Z)" + "Lorg/json/JSONObject;", "enabled", 1);
    Object tags = vm.construct("Lorg/json/JSONArray;");
    vm.call(tags, "put", "(Ljava/lang/Object;)" + "Lorg/json/JSONArray;", "a\nb");
    vm.call(json, "put", "(Ljava/lang/String;Ljava/lang/Object;)" + "Lorg/json/JSONObject;", "tags", tags);
    expect("{\"enabled\":true,\"tags\":[\"a\\nb\"]}", vm.call(json, "toString", "()Ljava/lang/String;"));
    Vm.Obj parser = vm.allocate("Lorg/json/JSONTokener;");
    vm.call(parser, "<init>", "(Ljava/lang/String;)V", "{\"args\":[12,true,\"a\\nb\",null]}");
    expect(1, vm.call(parser, "more", "()Z"));
    Object parsed = vm.call(parser, "nextValue", "()Ljava/lang/Object;");
    expect(0, vm.call(parser, "more", "()Z"));
    Object values = vm.call(parsed, "getJSONArray", "(Ljava/lang/String;)" + "Lorg/json/JSONArray;", "args");
    expect(12, vm.call(values, "getInt", "(I)I", 0));
    expect("a\nb", vm.call(values, "getString", "(I)Ljava/lang/String;", 2));
    expect("null", vm.call(vm.call(values, "get", "(I)Ljava/lang/Object;", 3), "toString", "()Ljava/lang/String;"));
    expect("tags", vm.call(vm.call(vm.call(json, "names", "()Lorg/json/JSONArray;"), "get", "(I)Ljava/lang/Object;", 1), "toString", "()Ljava/lang/String;"));
    Object loose = vm.construct("Lorg/json/JSONObject;", "(Ljava/lang/String;)V", "{a = 0x10; 'b': \"7.5\", c: [1,], /* no */ d: text}");
    expect(16, vm.call(loose, "optInt", "(Ljava/lang/String;)I", "a"));
    expect(7, vm.call(loose, "getInt", "(Ljava/lang/String;)I", "b"));
    expect("{\n  \"a\": 16,\n  \"b\": \"7.5\",\n  \"c\": [\n    1,\n    null\n  ],\n  \"d\": \"text\"\n}", vm.call(loose, "toString", "(I)Ljava/lang/String;", 2));
    try {
      vm.construct("Lorg/json/JSONObject;", "(Ljava/lang/String;)V", "[1]");
      throw new AssertionError("an array was read as an object");
    } catch (Vm.Thrown e) {
      expect("Value [1] of type org.json.JSONArray cannot be converted to JSONObject", vm.call(e.value, "getMessage", "()Ljava/lang/String;"));
    }
    Object wm = vm.call(context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "window");
    Object metrics = vm.call(wm, "getCurrentWindowMetrics", "()Landroid/view/WindowMetrics;");
    Object bounds = vm.call(metrics, "getBounds", "()Landroid/graphics/Rect;");
    expect(vm.framework.width, vm.call(bounds, "width", "()I"));
  }

  private static void selectorColor() {
    Vm vm = new Vm(List.of(), "fixture");
    vm.resources.configure(Path.of("testapks/view-fixture/view-fixture.apk"), "en-US");
    Vm.Obj context = vm.allocate("Landroid/content/Context;");
    Themes.set(context, vm.resources.identifier("App", "style", null));
    int style = vm.resources.identifier("Words", "style", null);
    Object array = vm.call(context, "obtainStyledAttributes", "(I[I)" + Themes.ARRAY, style,
        new int[]{A.textColor, 0});
    // The selector starts with disabled and checked states. getColor needs its unqualified entry.
    expect(0xff102030, vm.call(array, "getColor", "(II)I", 0, 0));
    expect(0xff123456, vm.call(array, "getColor", "(II)I", 1, 0xff123456));
    vm.call(array, "recycle", "()V");
  }

  private static void themes() {
    // The checked-in credentials APK includes AppCompat's drop-down styles and dimensions.
    Vm vm = new Vm(List.of(), "fixture");
    vm.resources.configure(Path.of("testapks/credentials-fixture/credentials-fixture-plain.apk"), "en-US");
    Vm.Obj context = vm.allocate("Landroid/content/Context;");
    Object theme = vm.call(context, "getTheme", "()" + Themes.THEME);
    vm.call(theme, "applyStyle", "(IZ)V", 0x7f0d00b4, 1);
    Vm.Obj value = vm.construct(Themes.VALUE);
    String resolve = "(I" + Themes.VALUE + "Z)Z";
    expect(1, vm.call(theme, "resolveAttribute", resolve, 0x010103b3, value, 1));
    expect(0x7f06002a, value.fields.get("resourceId"));
    expect(5, value.fields.get("type"));
    expect(1, vm.call(theme, "resolveAttribute", resolve, 0x010103b3, value, 0));
    expect(1, value.fields.get("type"));
    expect(0x7f06002a, value.fields.get("data"));
    expect(0, vm.call(theme, "resolveAttribute", resolve, 0x010103bb, value, 1));
    Object array = vm.call(context, "obtainStyledAttributes", "([I)" + Themes.ARRAY,
        new int[]{0x010103b3, 0x010103b4, 0x010103bb});
    vm.call(theme, "applyStyle", "(IZ)V", 0x7f0d00b5, 1);
    expect(1, vm.call(theme, "resolveAttribute", resolve, 0x010103bb, value, 1));
    expect(2, vm.call(array, "getIndexCount", "()I"));
    expect(16, vm.call(array, "getDimensionPixelSize", "(II)I", 0, -1));
    expect(8, vm.call(array, "getDimensionPixelSize", "(II)I", 1, -1));
    expect(0, vm.call(array, "hasValue", "(I)Z", 2));
    vm.call(array, "recycle", "()V");
    try {
      vm.call(array, "length", "()I");
      throw new AssertionError("read a recycled TypedArray");
    } catch (Vm.Thrown e) {
      if (!(e.value instanceof RuntimeException)) throw e;
    }
  }

  private static void alarms() throws Exception {
    Apk apk = Apk.read(Path.of("testapks/manifest-fixture/manifest-fixture.apk"));
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.framework.manifest = apk.manifest();
    vm.framework.clock = () -> 500;
    Vm.Obj context = vm.allocate("Landroid/content/Context;");
    Object manager = vm.call(context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "alarm");
    expect(0, vm.call(manager, "canScheduleExactAlarms", "()Z"));
    apk.manifest().startTag("uses-permission", java.util.Map.of("android:name", "android.permission.USE_EXACT_ALARM"));
    expect(1, vm.call(manager, "canScheduleExactAlarms", "()Z"));
    String make = "(Landroid/content/Context;ILandroid/content/Intent;I)" + PendingIntents.TYPE;
    String schedule = "(IJ" + PendingIntents.TYPE + ")V";
    Object intent = vm.construct(Extras.INTENT);
    vm.call(intent, "<init>", "(Landroid/content/Context;Ljava/lang/Class;)V", context,
        vm.classObject(apk.manifest().activity(null)));
    int flags = 0x44000000; // immutable, one-shot
    Object pending = vm.callStatic(PendingIntents.TYPE, "getActivity", make, context, 2, intent, flags);
    expect(pending, vm.callStatic(PendingIntents.TYPE, "getActivity", make, context, 2, intent, flags));
    Object info = vm.allocate(GuestAlarms.INFO);
    vm.call(info, "<init>", "(J" + PendingIntents.TYPE + ")V", System.currentTimeMillis() + 30000, pending);
    vm.call(manager, "setAlarmClock", "(" + GuestAlarms.INFO + PendingIntents.TYPE + ")V", info, pending);
    expect(info, vm.call(manager, "getNextAlarmClock", "()" + GuestAlarms.INFO));
    var launcher = Intents.of(intent).component;
    var alarms = GuestAlarms.of(vm);
    expect(false, alarms.restarts(launcher::equals)); // too far ahead
    vm.call(manager, "set", schedule, 1, System.currentTimeMillis() - 600000, pending);
    expect(false, alarms.restarts(launcher::equals));
    vm.call(manager, "setRepeating", "(IJJ" + PendingIntents.TYPE + ")V", 2, 550L, 60000L, pending);
    expect(false, alarms.restarts(launcher::equals));
    vm.call(manager, "set", schedule, 2, 550L, pending);
    expect(true, alarms.restarts(launcher::equals));
    expect(false, alarms.restarts(new Component(vm.framework.context.pkg, "other.Activity")::equals));
    vm.call(manager, "cancel", "(" + PendingIntents.TYPE + ")V", pending);
    // Of several activities, the one on top is the one that counts.
    Object other = vm.construct(Extras.INTENT);
    vm.call(other, "setClassName", "(Ljava/lang/String;Ljava/lang/String;)Landroid/content/Intent;", vm.framework.context.pkg, "other.Activity");
    for (var intents : List.of(new Vm.Obj[] {(Vm.Obj) intent}, new Vm.Obj[] {(Vm.Obj) other, (Vm.Obj) intent}, new Vm.Obj[] {(Vm.Obj) intent, (Vm.Obj) other})) {
      Object several = vm.callStatic(PendingIntents.TYPE, "getActivities", make.replace("ILandroid", "I[Landroid"), context, 3, intents, flags);
      vm.call(manager, "set", schedule, 2, 550L, several);
      expect(intents[intents.length - 1] == intent, alarms.restarts(launcher::equals));
      vm.call(manager, "cancel", "(" + PendingIntents.TYPE + ")V", several);
    }
    vm.call(manager, "set", schedule, 2, 550L, pending);
    vm.clockOffset = 86400000;
    vm.call(manager, "set", schedule, 1, vm.currentTimeMillis() + 100, pending);
    expect(true, alarms.restarts(launcher::equals));
    vm.call(manager, "cancel", "(" + PendingIntents.TYPE + ")V", pending);
    vm.clockOffset = 0;
    expect(false, alarms.restarts(launcher::equals));
    expect(null, vm.call(manager, "getNextAlarmClock", "()" + GuestAlarms.INFO));
    vm.call(manager, "setExactAndAllowWhileIdle", schedule, 2, 510L, pending);
    vm.call(manager, "setExactAndAllowWhileIdle", schedule, 2, 520L, pending);
    expect(false, vm.framework.loopers.dispatch(519));
    expect(true, vm.framework.loopers.dispatch(520));
    expect(false, vm.framework.loopers.dispatch(521));
    expect(null, vm.callStatic(PendingIntents.TYPE, "getActivity", make, context, 2, intent, flags | 0x20000000));
    try {
      vm.call(pending, "send", "()V");
      throw new AssertionError("one-shot PendingIntent delivered twice");
    } catch (Vm.Thrown e) {
      expect("Landroid/app/PendingIntent$CanceledException;", ((Vm.Obj) e.value).type);
    }
  }

  private static void measurements() {
    Vm vm = new Vm(List.of(), "fixture");
    var context = vm.allocate("Landroid/content/Context;");
    var parent = vm.allocate("Landroid/widget/RelativeLayout;");
    vm.call(parent, "<init>", "(Landroid/content/Context;)V", context);
    Vm.Obj[] children = new Vm.Obj[2];
    for (int i = 0; i < 2; i++) {
      children[i] = vm.allocate("Landroid/view/View;");
      vm.call(children[i], "<init>", "(Landroid/content/Context;)V", context);
      vm.call(children[i], "setId", "(I)V", i + 1);
      Vm.Obj params = vm.allocate("Landroid/widget/RelativeLayout$LayoutParams;");
      vm.call(params, "<init>", "(II)V", -1, i == 0 ? -1 : 96);
      vm.call(params, "addRule", "(II)V", i == 0 ? 2 : 12, i == 0 ? 2 : -1); // ABOVE child 2, ALIGN_PARENT_BOTTOM
      vm.call(parent, "addView", "(Landroid/view/View;Landroid/view/ViewGroup$LayoutParams;)V", children[i], params);
    }
    int width = (int) vm.callStatic(Measurements.SPEC, "makeMeasureSpec", "(II)I", 822, Measurements.EXACT);
    vm.call(parent, "measure", "(II)V", width, Measurements.EXACT | 1782);
    expect(822, vm.call(parent, "getMeasuredWidth", "()I"));
    vm.call(parent, "layout", "(IIII)V", 0, 0, 822, 1782);
    expect(1686, vm.call(children[0], "getBottom", "()I"));
    expect(1686, vm.call(children[1], "getTop", "()I"));
    expect(1782, vm.call(children[1], "getBottom", "()I"));
    Vm.Obj linear = vm.construct("Landroid/view/animation/LinearInterpolator;");
    Vm.Obj scroller = vm.allocate("Landroid/widget/Scroller;");
    vm.call(scroller, "<init>", "(Landroid/content/Context;Landroid/view/animation/Interpolator;)V", context, linear);
    vm.framework.clock = () -> 1000L;
    vm.call(scroller, "startScroll", "(IIIII)V", 12, 0, 60, 0, 200);
    vm.framework.clock = () -> 1100L;
    expect(1, vm.call(scroller, "computeScrollOffset", "()Z"));
    expect(42, vm.call(scroller, "getCurrX", "()I"));
    vm.framework.clock = () -> 1200L;
    expect(1, vm.call(scroller, "computeScrollOffset", "()Z"));
    expect(72, vm.call(scroller, "getCurrX", "()I"));
    expect(1, vm.call(scroller, "isFinished", "()Z"));
  }

  public static void main(String[] args) throws Exception {
    measurements();
    alarms();
    themes();
    selectorColor();
    packageManager();
    notifications();
    var dex = new DexFile(ByteBuffer.wrap(Files.readAllBytes(Path.of("testapks/translator-fixture/advice.dex"))));
    Vm vm = new Vm(List.of(dex), "fixture");
    startup(vm);
    clockApis(vm);
    Object type = vm.classObject("Lfixture/Reuse;");
    Object pkg = vm.call(type, "getPackage", "()Ljava/lang/Package;");
    expect("fixture", vm.call(pkg, "getName", "()Ljava/lang/String;"));
    expect(pkg, vm.call(vm.classObject("Lfixture/Reuse$Dispatcher;"), "getPackage", "()Ljava/lang/Package;"));
    expect(null, vm.call(vm.classObject("[I"), "getPackage", "()Ljava/lang/Package;"));
    expect("fixture", vm.call(vm.classObject("[Lfixture/Reuse;"), "getPackageName", "()Ljava/lang/String;"));

    Object marker = vm.classObject("Lnet/bytebuddy/asm/Advice$OnMethodEnter;");
    Object[] methods = (Object[]) vm.call(type, "getDeclaredMethods", "()[Ljava/lang/reflect/Method;");
    int matches = 0;
    for (Object method : methods) {
      Object name = vm.call(method, "getName", "()Ljava/lang/String;");
      boolean marked = name.equals("enter") || name.equals("enterPlain");
      expect(marked ? 1 : 0, vm.call(method, "isAnnotationPresent", "(Ljava/lang/Class;)Z", marker));
      Object annotation = vm.call(method, "getAnnotation", "(Ljava/lang/Class;)Ljava/lang/annotation/Annotation;", marker);
      if (marked) {
        expect(marker, vm.call(annotation, "annotationType", "()Ljava/lang/Class;"));
        matches++;
      } else expect(null, annotation);
    }
    expect(2, matches);

    Object component = vm.allocate("Landroid/content/ComponentName;");
    vm.call(component, "<init>", "(Landroid/content/Context;Ljava/lang/Class;)V",
        vm.allocate("Landroid/content/Context;"), type);
    expect("fixture", vm.call(component, "getPackageName", "()Ljava/lang/String;"));
    expect("fixture.Reuse", vm.call(component, "getClassName", "()Ljava/lang/String;"));
    expect("fixture/.Reuse", vm.call(component, "flattenToShortString", "()Ljava/lang/String;"));

    Set<Integer> ids = ConcurrentHashMap.newKeySet();
    IntStream.range(0, 256).parallel().forEach(i ->
        ids.add((int) vm.callStatic("Landroid/view/View;", "generateViewId", "()I")));
    for (int id = 1; id <= 256; id++) expect(true, ids.contains(id));
    System.out.println("ART startup API checks passed");
  }
}
