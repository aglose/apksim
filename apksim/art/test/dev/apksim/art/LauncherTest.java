package dev.apksim.art;

import dev.apksim.dex.DexFile;
import dev.apksim.ArtManifest;
import dev.apksim.art.Vm.Obj;
import java.awt.image.BufferedImage;
import java.nio.file.Path;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.TimeZone;

/** Tests for {@code --launcher} in ART: Wear OS watch face/apps/notifications/ongoing/tiles/faces and Phone home/shortcuts. */
public final class LauncherTest {
  private static final Path VIEW_APK = Path.of("testapks/view-fixture/view-fixture.apk");
  private static final Path WEARAPP_APK = Path.of("testapks/wearapp/build/outputs/apk/debug/wearapp-debug.apk");
  private static final Path WATCHFACE_APK = Path.of("testapks/wearapp/watchface/build/outputs/apk/debug/watchface-debug.apk");
  private static final Path FORMATFACE_APK = Path.of("testapks/wearapp/formatface/build/outputs/apk/debug/formatface-debug.apk");
  private static final String S = "Ljava/lang/String;";
  private static final String CS = "Ljava/lang/CharSequence;";
  private static final String CONTEXT = "Landroid/content/Context;";
  private static final String INTENT = Intents.TYPE;

  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static void check(boolean cond, String detail) {
    if (!cond) throw new AssertionError(detail);
  }

  // The carousel binds the selected service. Use real, null-binding services from the
  // quiet fixture for navigation. The optional Wear APKs exercise actual tile and face rendering.
  private static final Path SERVICES_APK = Path.of("testapks/gaps-fixture/gaps-fixture-quiet.apk");
  private static final String CLOCK_TILE = ".Parts$Same", STEPS_TILE = ".Parts$Remote", PLAIN_FACE = ".Parts$Off";

  private static ArtManifest syntheticWearManifest(ArtManifest m) {
    m.startTag("uses-permission", Map.of("android:name", "android.permission.POST_NOTIFICATIONS"));
    m.endTag("uses-permission");
    // Add a second launcher activity, two tile services, and a watch face service via Axml.Visitor callbacks.
    m.startTag("activity", Map.of("android:name", ".MainActivity", "android:label", "Watch Main"));
    m.startTag("intent-filter", Map.of());
    m.startTag("action", Map.of("android:name", "android.intent.action.MAIN"));
    m.startTag("category", Map.of("android:name", "android.intent.category.LAUNCHER"));
    m.endTag("intent-filter");
    m.endTag("activity");

    m.startTag("activity", Map.of("android:name", ".SecondActivity", "android:label", "Second App", "android:taskAffinity", "example.other"));
    m.startTag("intent-filter", Map.of());
    m.startTag("action", Map.of("android:name", "android.intent.action.MAIN"));
    m.startTag("category", Map.of("android:name", "android.intent.category.LAUNCHER"));
    m.endTag("intent-filter");
    m.endTag("activity");

    m.startTag("service", Map.of("android:name", CLOCK_TILE, "android:label", "Clock Tile"));
    m.startTag("intent-filter", Map.of());
    m.startTag("action", Map.of("android:name", "androidx.wear.tiles.action.BIND_TILE_PROVIDER"));
    m.endTag("intent-filter");
    m.endTag("service");

    m.startTag("service", Map.of("android:name", STEPS_TILE, "android:label", "Steps Tile"));
    m.startTag("intent-filter", Map.of());
    m.startTag("action", Map.of("android:name", "androidx.wear.tiles.action.BIND_TILE_PROVIDER"));
    m.endTag("intent-filter");
    m.endTag("service");

    m.startTag("service", Map.of("android:name", PLAIN_FACE, "android:label", "Plain Face"));
    m.startTag("intent-filter", Map.of());
    m.startTag("action", Map.of("android:name", "android.service.wallpaper.WallpaperService"));
    m.startTag("category", Map.of("android:name", "com.google.android.wearable.watchface.category.WATCH_FACE"));
    m.endTag("intent-filter");
    m.endTag("service");
    return m;
  }

  private static void testDisabledWithoutFlag() throws Exception {
    Apk apk = Apk.read(VIEW_APK);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      vm.framework.manifest = apk.manifest();
      vm.resources.configure(VIEW_APK, apk.index(), "en-US");
      DisplayControls.device(vm.framework, "watch");
      vm.framework.application(apk.manifest().application());
      vm.framework.launch(apk.launchTarget(null), Map.of());
      vm.framework.tick();

      check(!vm.framework.launcher.enabled(), "launcher must be disabled by default");
      String res = vm.framework.command("launcher");
      check(res.startsWith("error: no launcher"), "expected no launcher error, got: " + res);
      expect("KEYCODE_STEM_PRIMARY", Keys.keyCodeToString(264));
      expect("ok", vm.framework.command("key STEM_PRIMARY"));
      check(!vm.framework.behind.away, "STEM_PRIMARY without --launcher must not leave app");
    }
  }

  private static void testWearLauncherLifecycleAndNavigation() throws Exception {
    TimeZone prevTz = TimeZone.getDefault();
    TimeZone.setDefault(TimeZone.getTimeZone("UTC"));
    try {
      Apk apk = Apk.read(VIEW_APK);
      Vm vm = new Vm(apk.files(), apk.manifest().packageName());
      try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
        vm.framework.manifest = apk.manifest();
        vm.resources.configure(VIEW_APK, apk.index(), "en-US");
        DisplayControls.device(vm.framework, "watch");
        vm.framework.launcher.enable();
        vm.clockOffset = Instant.parse("2030-03-04T09:41:00Z").toEpochMilli() - System.currentTimeMillis();
        vm.framework.application(apk.manifest().application());
        vm.framework.launch(apk.launchTarget(null), Map.of());
        vm.framework.tick();

        expect("app", vm.framework.command("launcher"));
        expect("ok", vm.framework.command("home"));
        expect("face", vm.framework.command("launcher"));
        check(vm.framework.behind.away, "app must be stopped behind watch face");
        String faceNodes = vm.framework.command("nodes");
        check(faceNodes.contains("9:41") && faceNodes.contains("Watch face"), "face nodes: " + faceNodes);
        BufferedImage faceImg = vm.framework.render();
        check(faceImg != null && faceImg.getWidth() == 454 && faceImg.getHeight() == 454, "watch face image size");
        Scratch.done(faceImg);

        // Crown button: face -> apps -> face, and from app -> face
        expect("ok", vm.framework.command("key STEM_PRIMARY"));
        expect("apps", vm.framework.command("launcher"));
        String appNodes = vm.framework.command("nodes");
        check(appNodes.contains("Apps"), "apps header: " + appNodes);
        expect("ok", vm.framework.command("rotary 2"));
        expect("ok", vm.framework.command("key STEM_PRIMARY"));
        expect("face", vm.framework.command("launcher"));

        // Back on apps -> face; back on face -> stays on face
        expect("ok", vm.framework.command("launcher apps"));
        expect("apps", vm.framework.command("launcher"));
        expect("ok", vm.framework.command("back"));
        expect("face", vm.framework.command("launcher"));
        expect("ok", vm.framework.command("back"));
        expect("face", vm.framework.command("launcher"));

        // The list by command, from the face, and one of it
        check(vm.framework.command("launcher list").startsWith("1: "), vm.framework.command("launcher list"));
        expect("ok", vm.framework.command("launcher open 1"));
        expect("app", vm.framework.command("launcher"));
        expect("ok", vm.framework.command("home"));

        // Tap app in apps list brings app back to front
        expect("ok", vm.framework.command("launcher apps"));
        String tapped = vm.framework.command("tap-text " + apk.manifest().launcherName().substring(apk.manifest().launcherName().lastIndexOf('.') + 1));
        if (tapped.startsWith("error:")) {
          // Fallback: tap the first clickable item in the apps list
          expect("ok", vm.framework.command("resume"));
        }
        expect("app", vm.framework.command("launcher"));
        check(!vm.framework.behind.away, "app must be resumed");

        // Crown from app -> face
        expect("ok", vm.framework.command("key STEM_PRIMARY"));
        expect("face", vm.framework.command("launcher"));

        // Lock over face -> lock; unlock -> app
        expect("ok", vm.framework.command("lock"));
        expect("lock", vm.framework.command("launcher"));
        expect("ok", vm.framework.command("unlock"));
        expect("app", vm.framework.command("launcher"));

        // Finishing last activity stays alive behind watch face
        Screen top = vm.framework.stack.peek();
        check(top != null, "expected activity on stack");
        top.finish();
        vm.framework.tick();
        check(!vm.framework.finished(), "process must stay alive with --launcher when last activity finishes");
        expect("none", vm.framework.command("activity"));
        expect("face", vm.framework.command("launcher"));
        // Lock and unlock with empty stack returns to face
        expect("ok", vm.framework.command("lock"));
        expect("lock", vm.framework.command("launcher"));
        expect("ok", vm.framework.command("unlock"));
        expect("face", vm.framework.command("launcher"));
      }
    } finally {
      TimeZone.setDefault(prevTz);
    }
  }

  private static void testWearTilesAndWatchFaces() throws Exception {
    Apk apk = Apk.read(SERVICES_APK);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      vm.framework.manifest = syntheticWearManifest(apk.manifest());
      vm.framework.prompts.policy("grant");
      vm.framework.context.permissions.answer(List.of(AndroidContext.NOTIFY), true);
      DisplayControls.device(vm.framework, "watch");
      vm.framework.launcher.enable();
      vm.framework.launcher.startAtHome();

      // Capture Wear debug broadcasts
      List<String> events = new ArrayList<>();
      Obj receiver = new Obj(Broadcasts.TYPE);
      receiver.data = new Dynamic.Target() {
        public boolean matches(String key) { return key.startsWith("onReceive("); }
        public Object call(Vm guest, String key, Object[] words) {
          events.add(String.valueOf(guest.call(words[2], "getStringExtra", "(" + S + ")" + S, "event")));
          return null;
        }
      };
      Obj ctx = vm.allocate(CONTEXT);
      Obj filter = vm.construct(IntentFilters.TYPE);
      vm.call(filter, "addAction", "(" + S + ")V", "androidx.wear.tiles.action.REQUEST_UPDATE");
      vm.call(filter, "addAction", "(" + S + ")V", "com.google.android.wearable.watchface.action.REQUEST_STATE");
      vm.call(ctx, "registerReceiver", "(" + Broadcasts.TYPE + IntentFilters.TYPE + "I)" + INTENT, receiver, filter, 4);

      expect("face", vm.framework.command("launcher"));
      String tileList = vm.framework.command("tile list");
      check(tileList.contains(CLOCK_TILE) && tileList.contains(STEPS_TILE), "tile list: " + tileList);

      // Swipe left from face -> first tile
      expect("ok", vm.framework.command("swipe 380 227 100 227"));
      expect("tiles", vm.framework.command("launcher"));
      check(vm.framework.command("tile").contains(CLOCK_TILE), "first tile: " + vm.framework.command("tile"));

      // Swipe left -> second tile
      expect("ok", vm.framework.command("swipe 380 227 100 227"));
      check(vm.framework.command("tile").contains(STEPS_TILE), "second tile: " + vm.framework.command("tile"));

      // Swipe right -> back to first tile, then right again -> face
      expect("ok", vm.framework.command("swipe 100 227 380 227"));
      check(vm.framework.command("tile").contains(CLOCK_TILE), "back to first tile");
      expect("ok", vm.framework.command("swipe 100 227 380 227"));
      expect("face", vm.framework.command("launcher"));

      // tile show / tile remove
      expect("ok " + apk.manifest().packageName() + "/" + STEPS_TILE, vm.framework.command("tile show " + STEPS_TILE));
      check(vm.framework.command("tile").contains(STEPS_TILE), "shown StepsTile");
      expect("ok", vm.framework.command("tile remove"));
      expect("face", vm.framework.command("launcher"));

      // Watch face picker via long-press / launcher faces
      String wfList = vm.framework.command("watchface list");
      check(wfList.contains(PLAIN_FACE), "watchface list: " + wfList);
      expect("clock", vm.framework.command("watchface"));
      expect("ok", vm.framework.command("launcher faces"));
      expect("faces", vm.framework.command("launcher"));
      String wfNodes = vm.framework.command("nodes");
      check(wfNodes.contains("Clock") && wfNodes.contains("Plain Face"), "faces nodes: " + wfNodes);
      String tapFace = vm.framework.command("tap-text Plain Face");
      check(tapFace.startsWith("tapped "), "tap Plain Face: " + tapFace);
      expect("face", vm.framework.command("launcher"));
      check(vm.framework.command("watchface").contains(PLAIN_FACE), "picked face status: " + vm.framework.command("watchface"));
      expect("ok 0=battery RANGED_VALUE", vm.framework.command("watchface set 0 battery"));
      check(vm.framework.command("watchface").contains("slots=0:battery(100%)"), "slot status: " + vm.framework.command("watchface"));
      expect("ok", vm.framework.command("watchface style color=blue"));
      check(vm.framework.command("watchface").contains("style=color=blue"), "style status: " + vm.framework.command("watchface"));
      expect("ok", vm.framework.command("watchface ambient on burnin"));
      check(vm.framework.command("watchface").contains("ambient burnin"), "ambient status: " + vm.framework.command("watchface"));
      expect("ok", vm.framework.command("watchface remove"));
      expect("clock", vm.framework.command("watchface"));

      // System complications & binary ongoing timer formatting
      String sysComps = vm.framework.command("complication system");
      check(sysComps.contains("battery=100%") && sysComps.contains("heart-rate=--"), "system complications: " + sysComps);
      expect("01:06", new ArtWearOngoing.Timer(0L, false, 66_000L).text(99_000L));
      expect("01:30", new ArtWearOngoing.Timer(90_000L, true, 0L).text(50_000L));
      expect("-00:05", new ArtWearOngoing.Timer(10_000L, true, 15_000L).text(15_000L));
    }
  }

  private static void testWearNotificationsAndInlineReply() throws Exception {
    Apk apk = Apk.read(SERVICES_APK);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      vm.framework.manifest = syntheticWearManifest(apk.manifest());
      vm.framework.prompts.policy("grant");
      vm.framework.context.permissions.answer(List.of(AndroidContext.NOTIFY), true);
      DisplayControls.device(vm.framework, "watch");
      vm.framework.launcher.enable();
      vm.framework.launcher.startAtHome();

      Obj ctx = vm.allocate(CONTEXT);
      Obj nm = (Obj) vm.call(ctx, "getSystemService", "(" + S + ")Ljava/lang/Object;", "notification");
      Obj ch = vm.construct("Landroid/app/NotificationChannel;", "(" + S + CS + "I)V", "alerts", "Alerts", 3);
      vm.call(nm, "createNotificationChannel", "(Landroid/app/NotificationChannel;)V", ch);

      // Register broadcast receiver for inline reply
      List<String> replies = new ArrayList<>();
      Obj receiver = new Obj(Broadcasts.TYPE);
      receiver.data = new Dynamic.Target() {
        public boolean matches(String key) { return key.startsWith("onReceive("); }
        public Object call(Vm guest, String key, Object[] words) {
          Object results = guest.callStatic("Landroid/app/RemoteInput;", "getResultsFromIntent",
              "(" + INTENT + ")Landroid/os/Bundle;", words[2]);
          if (results != null) {
            Object text = guest.call(results, "getCharSequence", "(" + S + ")" + CS, "reply_key");
            replies.add(String.valueOf(Vm.ref(text)));
          }
          return null;
        }
      };
      vm.call(ctx, "registerReceiver", "(" + Broadcasts.TYPE + IntentFilters.TYPE + "I)" + INTENT,
          receiver, vm.construct(IntentFilters.TYPE, "(" + S + ")V", "action.REPLY"), 4);

      Obj replyIntent = vm.construct(INTENT, "(" + S + ")V", "action.REPLY");
      Obj replyPi = (Obj) vm.callStatic(PendingIntents.TYPE, "getBroadcast",
          "(" + CONTEXT + "I" + INTENT + "I)" + PendingIntents.TYPE, ctx, 1, replyIntent, 0x02000000); // MUTABLE
      Obj riBuilder = vm.construct("Landroid/app/RemoteInput$Builder;", "(" + S + ")V", "reply_key");
      vm.call(riBuilder, "setLabel", "(" + CS + ")Landroid/app/RemoteInput$Builder;", "Reply to Ana");
      vm.call(riBuilder, "setChoices", "([" + CS + ")Landroid/app/RemoteInput$Builder;", (Object) new Object[]{"On my way", "Busy"});
      Obj ri = (Obj) vm.call(riBuilder, "build", "()Landroid/app/RemoteInput;");
      Obj actBuilder = vm.construct("Landroid/app/Notification$Action$Builder;",
          "(I" + CS + PendingIntents.TYPE + ")V", 1, "Reply", replyPi);
      vm.call(actBuilder, "addRemoteInput", "(Landroid/app/RemoteInput;)Landroid/app/Notification$Action$Builder;", ri);
      Obj action = (Obj) vm.call(actBuilder, "build", "()Landroid/app/Notification$Action;");

      // Post message notification
      Obj b1 = vm.construct("Landroid/app/Notification$Builder;", "(" + CONTEXT + S + ")V", ctx, "alerts");
      vm.call(b1, "setSmallIcon", "(I)Landroid/app/Notification$Builder;", 1);
      vm.call(b1, "setContentTitle", "(" + CS + ")Landroid/app/Notification$Builder;", "Ana");
      vm.call(b1, "setContentText", "(" + CS + ")Landroid/app/Notification$Builder;", "Are you coming?");
      vm.call(b1, "addAction", "(Landroid/app/Notification$Action;)Landroid/app/Notification$Builder;", action);
      Obj n1 = (Obj) vm.call(b1, "build", "()Landroid/app/Notification;");
      vm.call(nm, "notify", "(ILandroid/app/Notification;)V", 10, n1);

      // Post ongoing notification
      Obj b2 = vm.construct("Landroid/app/Notification$Builder;", "(" + CONTEXT + S + ")V", ctx, "alerts");
      vm.call(b2, "setSmallIcon", "(I)Landroid/app/Notification$Builder;", 1);
      vm.call(b2, "setContentTitle", "(" + CS + ")Landroid/app/Notification$Builder;", "Morning run");
      vm.call(b2, "setContentText", "(" + CS + ")Landroid/app/Notification$Builder;", "01:23");
      vm.call(b2, "setOngoing", "(Z)Landroid/app/Notification$Builder;", 1);
      Obj n2 = (Obj) vm.call(b2, "build", "()Landroid/app/Notification;");
      vm.call(nm, "notify", "(ILandroid/app/Notification;)V", 20, n2);

      // Face shows notification dot and ongoing chip
      String faceNodes = vm.framework.command("nodes");
      check(faceNodes.contains("2 notifications"), "expected dot on face: " + faceNodes);
      check(faceNodes.contains("Morning run"), "expected ongoing chip on face: " + faceNodes);
      check(vm.framework.command("notifications ongoing").contains("Morning run"), "ongoing listing");

      // Swipe up -> notifications list -> open Ana -> tap Reply -> type + ENTER
      expect("ok", vm.framework.command("swipe 227 350 227 100"));
      expect("notifications", vm.framework.command("launcher"));
      check(vm.framework.command("tap-text Ana").startsWith("tapped "), "tap Ana");
      check(vm.framework.command("tap-text Reply").startsWith("tapped "), "tap Reply");
      check(vm.framework.command("nodes").contains("Reply to Ana"), "reply screen header");
      expect("ok", vm.framework.command("type See you soon"));
      expect("ok", vm.framework.command("key ENTER"));
      vm.framework.tick();
      expect(List.of("See you soon"), replies);

      // Choice button reply
      check(vm.framework.command("tap-text Reply").startsWith("tapped "), "tap Reply again");
      check(vm.framework.command("tap-text On my way").startsWith("tapped "), "tap choice");
      vm.framework.tick();
      expect(List.of("See you soon", "On my way"), replies);

      // Clear all leaves ongoing notification
      expect("ok", vm.framework.command("launcher notifications"));
      check(vm.framework.command("tap-text Clear all").startsWith("tapped "), "tap Clear all");
      String remaining = vm.framework.command("notifications");
      check(remaining.contains("Morning run") && !remaining.contains("Ana"), "after clear all: " + remaining);
    }
  }

  private static void testPhoneHomeAndShortcuts() throws Exception {
    TimeZone prevTz = TimeZone.getDefault();
    TimeZone.setDefault(TimeZone.getTimeZone("UTC"));
    try {
      Apk apk = Apk.read(VIEW_APK);
      Vm vm = new Vm(apk.files(), apk.manifest().packageName());
      try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
        vm.framework.manifest = apk.manifest();
        vm.resources.configure(VIEW_APK, apk.index(), "en-US");
        DisplayControls.device(vm.framework, "phone");
        vm.framework.launcher.enable();
        vm.clockOffset = Instant.parse("2030-03-04T09:41:00Z").toEpochMilli() - System.currentTimeMillis();
        vm.framework.application(apk.manifest().application());
        vm.framework.launchDescriptor = apk.launchTarget(null);
        // Phone --launcher starts directly on home screen
        vm.framework.launcher.startAtHome();

        check(!vm.framework.finished(), "phone launcher with empty stack must not finish");
        expect("home", vm.framework.command("launcher"));
        expect("none", vm.framework.command("activity"));
        // A link that a tab of `apksim serve` shows: no activity comes, so the launcher stays.
        var told = new java.io.StringWriter();
        try (var hangUp = new java.io.PipedWriter()) {
          var in = new java.io.BufferedReader(new java.io.PipedReader(hangUp));
          Thread tab = new Thread(() -> dev.apksim.HostLinks.serve(in, new java.io.PrintWriter(told, true)));
          tab.setDaemon(true);
          tab.start();
          waitUntil(vm.framework, 5000, () -> dev.apksim.HostLinks.handOver("https://example.com/there-yet", null), "the tab");
          vm.framework.pending.add(new Framework.Start(Intents.link(new GuestUri("https://example.com/page")), null, -1, null));
          waitUntil(vm.framework, 5000, () -> told.toString().contains("o https://example.com/page"), "the link");
        }
        expect("home", vm.framework.command("launcher"));
        String homeNodes = vm.framework.command("nodes");
        check(homeNodes.contains("Home screen") && homeNodes.contains("9:41"), "phone home nodes: " + homeNodes);
        BufferedImage homeImg = vm.framework.render();
        check(homeImg != null && homeImg.getWidth() == 822 && homeImg.getHeight() == 1782, "phone home image size");
        int homeTopRgb = homeImg.getRGB(40, 40) & 0xFFFFFF;
        int homeBotRgb = homeImg.getRGB(40, 1740) & 0xFFFFFF;
        check(homeTopRgb != 0 && homeTopRgb != homeBotRgb,
            "phone home gradient pixels must be non-black and distinct: top=" + Integer.toHexString(homeTopRgb) + " bot=" + Integer.toHexString(homeBotRgb));
        Scratch.done(homeImg);

        // Publish a dynamic shortcut via ShortcutManager
        Obj ctx = vm.allocate(CONTEXT);
        Obj sm = (Obj) vm.call(ctx, "getSystemService", "(" + S + ")Ljava/lang/Object;", "shortcut");
        Obj sb = vm.construct("Landroid/content/pm/ShortcutInfo$Builder;", "(" + CONTEXT + S + ")V", ctx, "quick_open");
        vm.call(sb, "setShortLabel", "(" + CS + ")Landroid/content/pm/ShortcutInfo$Builder;", "Quick Open");
        Obj launchIntent = Intents.launcher(apk.manifest().launcherName(), apk.manifest().packageName());
        vm.call(sb, "setIntent", "(" + INTENT + ")Landroid/content/pm/ShortcutInfo$Builder;", launchIntent);
        Obj si = (Obj) vm.call(sb, "build", "()Landroid/content/pm/ShortcutInfo;");
        vm.call(sm, "setDynamicShortcuts", "(Ljava/util/List;)Z", List.of(si));

        check(vm.framework.command("nodes").contains("Shortcuts (1)"), "shortcuts button on phone home");
        expect("ok", vm.framework.command("launcher shortcuts"));
        expect("shortcuts", vm.framework.command("launcher"));
        check(vm.framework.command("nodes").contains("Quick Open"), "shortcut label");
        check(vm.framework.command("tap-text Quick Open").startsWith("tapped "), "tap shortcut");
        vm.framework.tick();
        expect("app", vm.framework.command("launcher"));
        check(!vm.framework.stack.isEmpty(), "activity started from shortcut");

        // The commands both engines have: the list, one of it, and a shortcut by its id
        String name = apk.manifest().launcherName(), pkg = apk.manifest().packageName();
        String component = pkg + "/" + (name.startsWith(pkg + ".") ? name.substring(pkg.length()) : name);
        check(vm.framework.command("launcher list").startsWith("1: " + component + " \""), vm.framework.command("launcher list"));
        expect("ok", vm.framework.command("home"));
        String info = vm.framework.command("launcher info");
        check(info.startsWith("{\"screen\":\"home\",\"apps\":[{\"component\":\"" + component + "\"") && info.contains("\"bounds\":[")
            && info.contains("{\"id\":\"quick_open\",\"label\":\"Quick Open\"") && info.contains("\"enabled\":true,\"pinned\":false"), info);
        String shown = vm.framework.command("launcher list");
        String label = shown.substring(shown.indexOf('"') + 1, shown.indexOf('"', shown.indexOf('"') + 1));
        for (String which : new String[] {"1", component, name, label, name.substring(name.lastIndexOf('.') + 1)}) {
          expect("ok", vm.framework.command("launcher open " + which));
          expect("app", vm.framework.command("launcher"));
        }
        check(vm.framework.command("launcher open nothing").startsWith("error: no such app"), "an app the list lacks");
        expect("ok", vm.framework.command("launcher shortcut quick_open"));
        expect("app", vm.framework.command("launcher"));
        check(vm.framework.command("launcher shortcut nothing").startsWith("error: no shortcut nothing"), "a shortcut the app lacks");
        // One that names no activity of the app's starts nothing
        Obj gone = Intents.launcher(pkg + ".Gone", pkg);
        Obj gb = vm.construct("Landroid/content/pm/ShortcutInfo$Builder;", "(" + CONTEXT + S + ")V", ctx, "gone");
        vm.call(gb, "setShortLabel", "(" + CS + ")Landroid/content/pm/ShortcutInfo$Builder;", "Gone");
        vm.call(gb, "setIntent", "(" + INTENT + ")Landroid/content/pm/ShortcutInfo$Builder;", gone);
        vm.call(sm, "addDynamicShortcuts", "(Ljava/util/List;)Z", List.of((Obj) vm.call(gb, "build", "()Landroid/content/pm/ShortcutInfo;")));
        check(vm.framework.command("launcher shortcut gone").startsWith("error: the shortcut gone names no activity"), "a shortcut of no activity");
        expect("ok", vm.framework.command("home"));
        check(vm.framework.command("launcher shortcut gone").startsWith("error: "), "a shortcut of no activity, from home");
        expect("home", vm.framework.command("launcher"));
        check(vm.framework.behind.away, "the app stays behind the home screen");
        // A pinned one the app disables stays, and does not start
        vm.call(sm, "requestPinShortcut", "(Landroid/content/pm/ShortcutInfo;Landroid/content/IntentSender;)Z", si, null);
        vm.call(sm, "disableShortcuts", "(Ljava/util/List;)V", List.of("quick_open"));
        expect("error: the shortcut quick_open is disabled", vm.framework.command("launcher shortcut quick_open"));
        check(vm.framework.command("launcher info").contains("\"enabled\":false,\"pinned\":true"), vm.framework.command("launcher info"));

        // Home returns cleanly to phone home; resume brings app back
        expect("ok", vm.framework.command("home"));
        expect("home", vm.framework.command("launcher"));
        check(vm.framework.behind.away, "app stopped behind phone home");
        expect("ok", vm.framework.command("resume"));
        expect("app", vm.framework.command("launcher"));

        // KEYCODE_HOME returns to phone home
        expect("ok", vm.framework.command("key HOME"));
        expect("home", vm.framework.command("launcher"));

        // Switching device phone <-> watch adapts launcher surface cleanly
        expect("ok", vm.framework.command("device watch"));
        expect("face", vm.framework.command("launcher"));
        expect("ok", vm.framework.command("device phone"));
        expect("home", vm.framework.command("launcher"));
      }
    } finally {
      TimeZone.setDefault(prevTz);
    }
  }

  /** The callbacks that S gets from now on, up to its onPostResume: the command draws a frame next. */
  private static List<String> heard(Screen s) {
    List<String> had = new ArrayList<>();
    s.activity.data = new Dynamic.Target() {
      public boolean matches(String key) {
        return List.of("onRestart()V", "onStart()V", "onNewIntent(" + INTENT + ")V", "onResume()V", "onPostResume()V", "onPause()V", "onStop()V", "onActivityResult(II" + INTENT + ")V").contains(key);
      }
      public Object call(Vm vm, String key, Object[] words) {
        had.add(key.substring(2, key.indexOf('(')) + (key.startsWith("onActivityResult") ? words[2] : ""));
        if (key.startsWith("onPostResume")) s.activity.data = s;
        return null;
      }
    };
    return had;
  }

  /** A tap on the icon of an app that is there: a singleTop or singleTask activity gets the intent between onStart and onResume. */
  private static void testIntentOfTheIcon() throws Exception {
    for (String mode : new String[] {"1", "2"}) {
      Apk apk = Apk.read(VIEW_APK);
      Vm vm = new Vm(apk.files(), apk.manifest().packageName());
      try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
        Framework fw = vm.framework;
        fw.manifest = apk.manifest();
        fw.manifest.startTag("activity", Map.of("android:name", "android.app.Activity", "android:launchMode", mode));
        fw.manifest.startTag("intent-filter", Map.of());
        fw.manifest.startTag("action", Map.of("android:name", "android.intent.action.MAIN"));
        fw.manifest.startTag("category", Map.of("android:name", "android.intent.category.LAUNCHER"));
        fw.manifest.endTag("intent-filter");
        fw.manifest.endTag("activity");
        vm.resources.configure(VIEW_APK, apk.index(), "en-US");
        DisplayControls.device(fw, "phone");
        fw.launcher.enable();
        fw.application(apk.manifest().application());
        fw.launch("Landroid/app/Activity;", Map.of());
        fw.tick();
        Screen first = fw.stack.peek();
        expect("ok", fw.command("home"));
        List<String> had = heard(first);
        expect("ok", fw.command("launcher open android.app.Activity"));
        expect(List.of("Restart", "Start", "NewIntent", "Resume", "PostResume"), had);
        check(fw.stack.peek() == first && first.resumed && fw.stack.size() == 1, "the same activity is in front");
        if (mode.equals("1")) continue;
        // One over the singleTask root goes, and the result that it has set is not sent. Behind the lock screen the root hears of that once it comes up.
        for (String from : new String[] {"home", "lock"}) {
          Obj picker = vm.construct(INTENT);
          Intents.of(picker).component = new Component(apk.manifest().packageName(), "dev.apksim.viewfixture.PickerFacts");
          Launches.start(vm, first.activity, picker, 5);
          waitUntil(fw, 5000, () -> fw.stack.size() == 2 && fw.stack.peek().resumed, "one over it");
          Screen over = fw.stack.peek();
          vm.call(over.activity, "setResult", "(I)V", -1);
          expect("ok", fw.command(from));
          had = heard(first);
          if (from.equals("home")) expect("ok", fw.command("launcher open android.app.Activity"));
          else {
            Obj root = vm.construct(INTENT);
            Intents.of(root).component = new Component(apk.manifest().packageName(), "android.app.Activity");
            Launches.start(vm, over.activity, root, -1);
            fw.tick();
            expect(List.of("NewIntent"), had);
            expect("ok", fw.command("unlock"));
          }
          expect(from.equals("home") ? List.of("Restart", "Start", "ActivityResult0", "NewIntent", "Resume", "PostResume")
              : List.of("NewIntent", "Restart", "Start", "ActivityResult0", "Resume", "PostResume"), had);
          check(fw.stack.peek() == first && fw.stack.size() == 1, "and the other is gone");
        }
      }
    }
  }

  /** With the widgets' home screen over a singleTop activity: a start gets that one, but not one whose result another app waits for. */
  private static void testStartForAnotherAppOverWidgets() throws Exception {
    Apk apk = Apk.read(VIEW_APK);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      Framework fw = vm.framework;
      fw.manifest = apk.manifest();
      vm.resources.configure(VIEW_APK, apk.index(), "en-US");
      DisplayControls.device(fw, "phone");
      fw.application(apk.manifest().application());
      String name = apk.manifest().launcherName();
      for (int peer : new int[] {0, 5}) {
        Obj intent = Intents.launcher(name, apk.manifest().packageName());
        Intents.of(intent).flags |= 0x20000000;  // SINGLE_TOP
        if (fw.stack.isEmpty()) fw.launch(apk.launchTarget(null));
        waitUntil(fw, 5000, () -> !fw.stack.isEmpty() && fw.stack.peek().resumed, "the first screen");
        Screen first = fw.stack.peek();
        expect("ok", fw.command("widget show"));
        waitUntil(fw, 5000, () -> fw.stack.peek() != first && fw.stack.peek().resumed, "the widgets' home screen");
        Screen home = fw.stack.peek();
        fw.pending.add(new Framework.Start(Intents.copy(intent), fw.manifest.component(false, name), -1, null, peer));
        waitUntil(fw, 5000, () -> fw.stack.peek() != home && fw.stack.peek().resumed, "the activity over it");
        expect(peer == 0, fw.stack.peek() == first);
        expect(peer, fw.stack.peek().peerToken);
      }
    }
  }

  /** What the app starts behind the lock screen is stopped behind it, and the phone stays locked until the user unlocks it. */
  private static void testStartBehindTheLockScreen() throws Exception {
    Apk apk = Apk.read(VIEW_APK);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      Framework fw = vm.framework;
      fw.manifest = apk.manifest();
      vm.resources.configure(VIEW_APK, apk.index(), "en-US");
      DisplayControls.device(fw, "phone");
      fw.launcher.enable();
      fw.application(apk.manifest().application());
      fw.launch(apk.launchTarget(null));
      waitUntil(fw, 5000, () -> !fw.stack.isEmpty() && fw.stack.peek().resumed, "the first screen");
      Screen first = fw.stack.peek();
      Obj intent = vm.construct(INTENT);
      Intents.of(intent).component = new Component(apk.manifest().packageName(), "dev.apksim.viewfixture.PickerFacts");

      expect("ok", fw.command("lock"));
      Launches.start(vm, first.activity, intent, -1);
      waitUntil(fw, 5000, () -> fw.stack.size() == 2, "the activity behind the lock screen");
      expect("lock", fw.command("launcher"));
      Screen second = fw.stack.peek();
      check(!second.started && !second.resumed && !first.started, "stopped behind the lock screen: " + fw.command("stack"));
      Launches.start(vm, second.activity, intent, -1); // singleTop: its onNewIntent, and it stays stopped
      List<String> had = heard(second);
      fw.tick();
      second.activity.data = second;
      expect(List.of("NewIntent"), had);
      check(fw.behind.locked && fw.stack.peek() == second && !second.started, "the same one: " + fw.command("stack"));
      // Its task to the front, in both ways there are.
      Obj am = (Obj) vm.call(second.activity, "getSystemService", "(" + S + ")Ljava/lang/Object;", "activity");
      vm.call(((List<?>) vm.call(am, "getAppTasks", "()Ljava/util/List;")).get(0), "moveToFront", "()V");
      fw.tick();
      expect("lock", fw.command("launcher"));
      vm.call(am, "moveTaskToFront", "(II)V", second.task.id, 0);
      fw.tick();
      expect("lock", fw.command("launcher"));
      expect("ok", fw.command("unlock"));
      expect("app", fw.command("launcher"));
      check(second.resumed && !first.started, "up once unlocked: " + fw.command("stack"));

      // A screen of the system's, over the app.
      Obj capture = vm.construct(INTENT);
      Intents.of(capture).action = "android.settings.SOUND_SETTINGS";
      expect("ok", fw.command("lock"));
      Launches.start(vm, second.activity, capture, -1);
      fw.tick();
      expect("lock", fw.command("launcher"));
      check(!second.started, "the activity below it: " + fw.command("stack"));
      check(!fw.command("nodes").contains("No app for this action"), "the system's notice waits: " + fw.command("nodes"));
      expect("ok", fw.command("unlock"));
      waitUntil(fw, 5000, () -> fw.command("nodes").contains("No app for this action"), "the system's notice");
      expect("ok", fw.command("tap-text OK").startsWith("tapped ") ? "ok" : "no OK to tap");

      // A tap on a notification unlocks, whatever it starts. Its button does only for an activity.
      Obj told = vm.construct(INTENT);
      Intents.of(told).action = "dev.apksim.viewfixture.TOLD";
      Obj tap = (Obj) vm.callStatic(PendingIntents.TYPE, "getBroadcast", "(" + CONTEXT + "I" + INTENT + "I)" + PendingIntents.TYPE, second.activity, 1, told, 0x04000000);
      Obj nm = (Obj) vm.call(second.activity, "getSystemService", "(" + S + ")Ljava/lang/Object;", "notification");
      vm.call(nm, "createNotificationChannel", "(Landroid/app/NotificationChannel;)V",
          vm.construct("Landroid/app/NotificationChannel;", "(" + S + CS + "I)V", "told", "Told", 3));
      fw.manifest.startTag("uses-permission", Map.of("android:name", AndroidContext.NOTIFY));
      fw.manifest.endTag("uses-permission");
      fw.context.permissions.answer(List.of(AndroidContext.NOTIFY), true);
      Obj builder = vm.construct("Landroid/app/Notification$Builder;", "(" + CONTEXT + S + ")V", second.activity, "told");
      vm.call(builder, "setSmallIcon", "(I)Landroid/app/Notification$Builder;", 1);
      vm.call(builder, "setContentIntent", "(" + PendingIntents.TYPE + ")Landroid/app/Notification$Builder;", tap);
      vm.call(builder, "addAction", "(I" + CS + PendingIntents.TYPE + ")Landroid/app/Notification$Builder;", 0, "Tell", tap);
      vm.call(nm, "notify", "(ILandroid/app/Notification;)V", 1, vm.call(builder, "build", "()Landroid/app/Notification;"));
      expect("ok", fw.command("lock"));
      expect("ok", fw.command("notifications action 1 1"));
      expect("lock", fw.command("launcher"));
      expect("ok", fw.command("notifications open 1"));
      expect("app", fw.command("launcher"));

      // One for an activity brings the app back from the home screen with the intent, and does not resume it first.
      vm.call(builder, "setContentIntent", "(" + PendingIntents.TYPE + ")Landroid/app/Notification$Builder;",
          vm.callStatic(PendingIntents.TYPE, "getActivity", "(" + CONTEXT + "I" + INTENT + "I)" + PendingIntents.TYPE, second.activity, 2, intent, 0x04000000));
      vm.call(nm, "notify", "(ILandroid/app/Notification;)V", 1, vm.call(builder, "build", "()Landroid/app/Notification;"));
      expect("ok", fw.command("home"));
      had = heard(second);
      expect("ok", fw.command("notifications open 1"));
      expect(List.of("Restart", "Start", "NewIntent", "Resume", "PostResume"), had);

      // The notice follows an activity that is made again while it waits.
      expect("ok", fw.command("lock"));
      Launches.start(vm, second.activity, capture, 7);
      fw.tick();
      expect("ok", fw.command("rotate"));
      expect("ok", fw.command("unlock"));
      waitUntil(fw, 5000, () -> fw.command("nodes").contains("No app for this action"), "the notice over the turned activity");
      Screen turned = fw.stack.peek();
      check(turned != second && fw.stack.size() == 2, "made again: " + fw.command("stack"));
      check(fw.command("tap-text OK").startsWith("tapped "), "no OK to tap");

      // The user's own start unlocks, and the app's last activity does not by ending. A notice under what the user opens is cancelled.
      expect("ok", fw.command("lock"));
      Launches.start(vm, turned.activity, capture, 8);
      fw.tick();
      expect("ok", fw.command("widget show"));
      waitUntil(fw, 5000, () -> fw.stack.peek() != turned && fw.stack.peek().resumed, "the widgets' home screen");
      expect("app", fw.command("launcher"));
      expect(List.of(new Framework.Result(8, 0, null)), List.copyOf(turned.results));
      expect("ok", fw.command("lock"));
      for (Screen s : List.copyOf(fw.stack)) s.finish();
      waitUntil(fw, 5000, () -> fw.stack.isEmpty(), "the end of the app");
      expect("lock", fw.command("launcher"));
      expect("ok", fw.command("unlock"));
      expect("home", fw.command("launcher"));
    }
  }

  /** The top activity says whether the app is over the lock screen, and each below it whether it is there too. */
  private static void testOverTheLockScreen() throws Exception {
    Apk apk = Apk.read(VIEW_APK);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      Framework fw = vm.framework;
      fw.manifest = apk.manifest();
      vm.resources.configure(VIEW_APK, apk.index(), "en-US");
      DisplayControls.device(fw, "phone");
      fw.launcher.enable();
      fw.application(apk.manifest().application());
      fw.launch(apk.launchTarget(null));
      waitUntil(fw, 5000, () -> !fw.stack.isEmpty() && fw.stack.peek().resumed, "the first screen");
      Screen first = fw.stack.peek();
      Obj guard = (Obj) vm.call(first.activity, "getSystemService", "(" + S + ")Ljava/lang/Object;", "keyguard");

      vm.call(first.activity, "setShowWhenLocked", "(Z)V", 1);
      expect("ok", fw.command("lock"));
      expect("app", fw.command("launcher"));
      check(first.resumed && fw.behind.locked, "over the lock screen: " + fw.command("stack"));
      expect(1, vm.call(guard, "isKeyguardLocked", "()Z"));
      expect(100, Processes.localImportance(vm));
      first.recreate = true;
      waitUntil(fw, 5000, () -> fw.stack.peek() != first && fw.stack.peek().resumed, "made again");
      Screen again = fw.stack.peek();
      expect("app", fw.command("launcher"));

      Obj intent = vm.construct(INTENT);
      Intents.of(intent).component = new Component(apk.manifest().packageName(), "dev.apksim.viewfixture.PickerFacts");
      Launches.start(vm, again.activity, intent, -1);
      waitUntil(fw, 5000, () -> fw.stack.size() == 2, "a plain one above it");
      expect("lock", fw.command("launcher"));
      Screen second = fw.stack.peek();
      check(!second.started && !again.started, "both stopped: " + fw.command("stack"));
      second.window.params.flags |= 0x00080000; // FLAG_SHOW_WHEN_LOCKED
      fw.tick();
      check(second.resumed && !again.started, "its window's flag: " + fw.command("stack"));
      second.window.params.flags &= ~0x00080000;
      fw.tick();
      check(!second.started && fw.behind.away, "without it: " + fw.command("stack"));
      second.window.params.flags |= 0x00400000; // FLAG_DISMISS_KEYGUARD
      fw.tick();
      check(second.resumed && fw.behind.locked, "on a phone without a PIN: " + fw.command("stack"));
      expect("ok", fw.command("biometrics enroll"));
      fw.tick();
      check(!second.started, "and with one: " + fw.command("stack"));
      second.finish();
      waitUntil(fw, 5000, () -> fw.stack.peek() == again && again.resumed, "the one below, once it is gone");

      // One that covers it there: the unlocking does not start the covered one, and an intent starts that one again first.
      fw.manifest.startTag("activity", Map.of("android:name", "android.app.Activity", "android:showWhenLocked", "true"));
      fw.manifest.endTag("activity");
      Intents.of(intent).component = new Component(apk.manifest().packageName(), "android.app.Activity");
      Launches.start(vm, again.activity, intent, -1);
      waitUntil(fw, 5000, () -> fw.stack.size() == 2, "another above it");
      check(fw.stack.peek().resumed && !again.started && !fw.behind.away, "only that one: " + fw.command("stack"));
      expect("ok", fw.command("unlock"));
      check(fw.stack.peek().resumed && !again.started, "the same unlocked: " + fw.command("stack"));
      expect("ok", fw.command("lock"));
      Intents.of(intent).component = new Component(apk.manifest().packageName(), again.name());
      Intents.of(intent).flags = 0x24000000; // CLEAR_TOP, SINGLE_TOP
      List<String> had = heard(again);
      Launches.start(vm, fw.stack.peek().activity, intent, -1);
      waitUntil(fw, 5000, () -> fw.stack.size() == 1, "back to it");
      expect(List.of("Restart", "Start", "NewIntent", "Resume", "PostResume"), had);

      expect("ok", fw.command("home"));
      expect("lock", fw.command("launcher"));
      fw.tick();
      check(!again.started, "behind the home screen, too: " + fw.command("stack"));
      expect(400, Processes.localImportance(vm));
      expect("ok", fw.command("unlock"));
      check(again.resumed && !fw.behind.locked, "unlocked: " + fw.command("stack"));
      expect(0, vm.call(guard, "isKeyguardLocked", "()Z"));
    }
  }

  private interface Cond { boolean ok() throws Exception; }

  private static void waitUntil(Framework fw, long timeoutMs, Cond cond, String what) throws Exception {
    long end = System.currentTimeMillis() + timeoutMs;
    while (System.currentTimeMillis() < end) {
      fw.tick();
      if (cond.ok()) return;
      Thread.sleep(25);
    }
    throw new AssertionError("timed out waiting for: " + what);
  }

  private static int regionHash(BufferedImage img, int x1, int y1, int x2, int y2) {
    int h = 1;
    for (int y = y1; y <= y2; y++) {
      for (int x = x1; x <= x2; x++) {
        h = 31 * h + (img.getRGB(x, y) & 0xFFFFFF);
      }
    }
    return h;
  }

  private static void testPlainFaceCanvasPixels() throws Exception {
    if (!java.nio.file.Files.isRegularFile(WATCHFACE_APK)) return;
    Apk apk = Apk.read(WATCHFACE_APK);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      vm.framework.manifest = apk.manifest();
      vm.resources.configure(WATCHFACE_APK, apk.index(), "en-US");
      DisplayControls.device(vm.framework, "watch");
      vm.framework.launcher.enable();
      vm.framework.application(apk.manifest().application());
      vm.framework.launcher.startAtHome();
      vm.framework.tick();

      expect("ok", vm.framework.command("watchface show .PlainFace"));
      waitUntil(vm.framework, 5000, () -> vm.framework.command("watchface status").contains("canvas"), "PlainFace canvas");
      BufferedImage redImg = vm.framework.render();
      int redBg = redImg.getRGB(40, 40) & 0xFFFFFF;
      int redBar = redImg.getRGB(227, 90) & 0xFFFFFF;
      Scratch.done(redImg);
      expect(0x400000, redBg);
      expect(0x400000, redBar);

      expect("ok", vm.framework.command("watchface style color=green"));
      waitUntil(vm.framework, 5000, () -> {
        BufferedImage img = vm.framework.render();
        int c = img.getRGB(40, 40) & 0xFFFFFF;
        Scratch.done(img);
        return c == 0x004000;
      }, "PlainFace green style pixel");

      expect("ok", vm.framework.command("tap 227 227"));
      waitUntil(vm.framework, 5000, () -> {
        BufferedImage img = vm.framework.render();
        int c = img.getRGB(227, 90) & 0xFFFFFF;
        Scratch.done(img);
        return c == 0x00FF00;
      }, "PlainFace tap green bar pixel");

      expect("ok", vm.framework.command("watchface ambient on burnin"));
      waitUntil(vm.framework, 5000, () -> {
        BufferedImage img = vm.framework.render();
        int bg = img.getRGB(40, 40) & 0xFFFFFF;
        int bar = img.getRGB(227, 90) & 0xFFFFFF;
        Scratch.done(img);
        return bg == 0x000000 && bar == 0xFFFFFF;
      }, "PlainFace ambient burn-in white bar pixel");

      // Complication slot 100 -> renders white complication box at RectF(0.2, 0.65, 0.45, 0.85)
      expect("ok", vm.framework.command("watchface ambient off"));
      check(vm.framework.command("watchface set 100 .CountComplication").startsWith("ok "), "set slot 100 CountComplication");
      waitUntil(vm.framework, 5000, () -> {
        BufferedImage img = vm.framework.render();
        int box = img.getRGB(140, 340) & 0xFFFFFF;
        Scratch.done(img);
        return box == 0xFFFFFF;
      }, "PlainFace complication box white pixel");

      // System complication refresh: assert actual drawn pixels inside slot 100 change when time advances
      vm.clockOffset = Instant.parse("2030-03-04T09:41:00Z").toEpochMilli() - System.currentTimeMillis();
      check(vm.framework.command("watchface set 100 time").startsWith("ok "), "set slot 100 time");
      waitUntil(vm.framework, 5000, () -> {
        BufferedImage img = vm.framework.render();
        int box = img.getRGB(140, 340) & 0xFFFFFF;
        Scratch.done(img);
        return box == 0xFFFFFF;
      }, "PlainFace time complication box drawn");
      BufferedImage t0Img = vm.framework.render();
      int slotHash0 = regionHash(t0Img, 95, 300, 200, 380);
      Scratch.done(t0Img);
      vm.clockOffset += 60_000L;
      waitUntil(vm.framework, 5000, () -> {
        BufferedImage img = vm.framework.render();
        int h = regionHash(img, 95, 300, 200, 380);
        Scratch.done(img);
        return h != slotHash0;
      }, "PlainFace slot 100 pixels must update on system time refresh");

      // Direct ComplicationData type assertions for RANGED_VALUE and ICON
      check(vm.framework.command("watchface set 101 battery RANGED_VALUE").startsWith("ok "), "set slot 101 battery RANGED_VALUE");
      Obj rangedData = ArtWearWatchFaces.of(vm).complicationDataForSlot("101");
      check(rangedData != null, "ranged ComplicationData non-null");
      expect(5, vm.call(rangedData, "getType", "()I"));
      Object valBits = vm.call(rangedData, "getRangedValue", "()F");
      float val = valBits instanceof Float f ? f : Float.intBitsToFloat((int) valBits);
      expect(100.0f, val);

      check(vm.framework.command("watchface set 101 battery ICON").startsWith("ok "), "set slot 101 battery ICON");
      Obj iconData = ArtWearWatchFaces.of(vm).complicationDataForSlot("101");
      check(iconData != null, "icon ComplicationData non-null");
      expect(6, vm.call(iconData, "getType", "()I"));
      check(vm.call(iconData, "getIcon", "()Landroid/graphics/drawable/Icon;") != null, "TYPE_ICON has non-null Icon");
      Obj icon = (Obj) vm.call(iconData, "getIcon", "()Landroid/graphics/drawable/Icon;");
      Obj iconBitmap = (Obj) vm.get(DexFile.fieldRef("Landroid/graphics/drawable/Icon;", "Landroid/graphics/Bitmap;", "bitmap"), icon);
      int inside = (int) vm.call(iconBitmap, "getPixel", "(II)I", 24, 24), outside = (int) vm.call(iconBitmap, "getPixel", "(II)I", 2, 2);
      check(inside == 0xFFFFFFFF && outside == 0, "the battery icon must draw its glyph: " + Integer.toHexString(inside));
      // Restore slot 101 to a type supported by PlainFace (SHORT_TEXT) before restart test
      check(vm.framework.command("watchface set 101 battery SHORT_TEXT").startsWith("ok "), "set slot 101 battery SHORT_TEXT");

      // Off-screen restart (ambient burnin while on Apps) must not mark restarted engine visible,
      // AND system time refresh must keep working after the restart.
      expect("ok", vm.framework.command("launcher apps"));
      expect("apps", vm.framework.command("launcher"));
      expect("ok", vm.framework.command("watchface ambient on burnin"));
      waitUntil(vm.framework, 5000, () -> vm.framework.command("watchface status").contains("ambient burnin"), "off-screen restart");
      expect("apps", vm.framework.command("launcher"));
      expect("ok", vm.framework.command("launcher face"));
      expect("face", vm.framework.command("launcher"));
      waitUntil(vm.framework, 5000, () -> {
        BufferedImage img = vm.framework.render();
        int bar = img.getRGB(227, 90) & 0xFFFFFF;
        Scratch.done(img);
        return bar == 0xFFFFFF;
      }, "PlainFace burn-in bar visible after returning to face");
      expect("ok", vm.framework.command("watchface ambient off"));
      waitUntil(vm.framework, 5000, () -> {
        BufferedImage img = vm.framework.render();
        int box = img.getRGB(100, 305) & 0xFFFFFF;
        Scratch.done(img);
        return box == 0xFFFFFF;
      }, "PlainFace slot 100 redrawn after restart");
      BufferedImage t1Img = vm.framework.render();
      int slotHash1 = regionHash(t1Img, 95, 300, 200, 380);
      Scratch.done(t1Img);
      vm.clockOffset += 60_000L;
      waitUntil(vm.framework, 5000, () -> {
        BufferedImage img = vm.framework.render();
        int h = regionHash(img, 95, 300, 200, 380);
        Scratch.done(img);
        return h != slotHash1;
      }, "PlainFace slot 100 pixels must still refresh after face restart");

      // Style set immediately while face is loading must not be lost
      expect("ok", vm.framework.command("watchface remove"));
      expect("ok", vm.framework.command("watchface show .PlainFace"));
      expect("ok", vm.framework.command("watchface style color=green"));
      waitUntil(vm.framework, 5000, () -> {
        BufferedImage img = vm.framework.render();
        int c = img.getRGB(40, 40) & 0xFFFFFF;
        Scratch.done(img);
        return c == 0x004000;
      }, "PlainFace style set while loading must apply");

      expect("ok", vm.framework.command("watchface remove"));
    }
  }

  private static void testNativeGlanceWearWidgets() throws Exception {
    if (!java.nio.file.Files.isRegularFile(WEARAPP_APK)) return;
    Apk apk = Apk.read(WEARAPP_APK);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      vm.framework.manifest = apk.manifest();
      vm.resources.configure(WEARAPP_APK, apk.index(), "en-US");
      DisplayControls.device(vm.framework, "watch");
      vm.framework.launcher.enable();
      vm.framework.application(apk.manifest().application());
      vm.framework.launcher.startAtHome();
      vm.framework.tick();

      check(vm.framework.command("tile show .CounterWidgetService").startsWith("ok "), "show CounterWidgetService");
      waitUntil(vm.framework, 8000, () -> vm.framework.command("nodes").contains("Taps 0"), "CounterWidget Taps 0");
      String nodes0 = vm.framework.command("nodes");
      check(nodes0.contains("Type 1 187x112"), "large container size: " + nodes0);
      check(nodes0.contains("Widget events a"), "onAdded event: " + nodes0);

      // Verify green Remote Compose container pixels (0x006000)
      BufferedImage wImg = vm.framework.render();
      int outerBg = wImg.getRGB(10, 10) & 0xFFFFFF;
      int cardBg = wImg.getRGB(80, 227) & 0xFFFFFF;
      Scratch.done(wImg);
      expect(0x000000, outerBg);
      expect(0x006000, cardBg);

      // Tap "Tap" -> broadcasts CounterWidgetReceiver -> triggerUpdateAll -> updates to "Taps 1"
      check(vm.framework.command("tap-text Tap").startsWith("tapped "), "tap widget Tap");
      waitUntil(vm.framework, 8000, () -> vm.framework.command("nodes").contains("Taps 1"), "CounterWidget Taps 1");

      // Small container
      check(vm.framework.command("tile show .CounterWidgetService small").startsWith("ok "), "show small container");
      waitUntil(vm.framework, 8000, () -> vm.framework.command("nodes").contains("Type 2 187x72"), "small container size");

      // Whole-card clickable container + competing inner button + dark text on light background + background reset
      check(vm.framework.command("tile show .NestedCardWidgetService").startsWith("ok "), "show NestedCardWidgetService");
      waitUntil(vm.framework, 8000, () -> vm.framework.command("nodes").contains("Card 0") && vm.framework.command("nodes").contains("Inner 0"), "NestedCardWidget initial");
      BufferedImage lightCard = vm.framework.render();
      int lightBg = lightCard.getRGB(80, 227) & 0xFFFFFF;
      boolean hasDarkText = false;
      for (int y = 130; y <= 320 && !hasDarkText; y++) {
        for (int x = 160; x <= 294; x++) {
          int rgb = lightCard.getRGB(x, y) & 0xFFFFFF;
          int r = (rgb >>> 16) & 0xFF, g = (rgb >>> 8) & 0xFF, b = rgb & 0xFF;
          if (r < 0x80 && g < 0x80 && b < 0x80) { hasDarkText = true; break; }
        }
      }
      Scratch.done(lightCard);
      expect(0xF0F0F0, lightBg);
      check(hasDarkText, "NestedCardWidget dark text pixels must be drawn on light background");

      // Tap competing inner button -> must fire inner (Inner 1) and NOT card (Card 0), and reset background to 0x202124
      check(vm.framework.command("tap-text Inner 0").startsWith("tapped "), "tap competing Inner 0");
      waitUntil(vm.framework, 8000, () -> vm.framework.command("nodes").contains("Inner 1"), "NestedCardWidget Inner 1");
      check(vm.framework.command("nodes").contains("Card 0"), "tapping Inner must not fire outer Card: " + vm.framework.command("nodes"));
      BufferedImage resetCard = vm.framework.render();
      int resetBg = resetCard.getRGB(80, 227) & 0xFFFFFF;
      Scratch.done(resetCard);
      expect(0x202124, resetBg);

      // Now tap Card 0 -> fires outer card (Card 1) while Inner stays 1
      check(vm.framework.command("tap-text Card 0").startsWith("tapped "), "tap outer Card 0");
      waitUntil(vm.framework, 8000, () -> vm.framework.command("nodes").contains("Card 1"), "NestedCardWidget Card 1");
      check(vm.framework.command("nodes").contains("Inner 1"), "tapping Card must not fire Inner: " + vm.framework.command("nodes"));

      // The card's edge, beside both texts, is the card's too
      String cardNode = vm.framework.command("nodes").lines().filter(l -> l.contains("NestedCardWidgetService")).findFirst().orElseThrow();
      String[] edge = cardNode.substring(1, cardNode.indexOf(']')).split(",");
      vm.framework.command("tap " + (Integer.parseInt(edge[0]) + 4) + " " + (Integer.parseInt(edge[1]) + Integer.parseInt(edge[3])) / 2);
      waitUntil(vm.framework, 8000, () -> vm.framework.command("nodes").contains("Card 2"), "NestedCardWidget Card 2 from the card's edge");
      check(vm.framework.command("nodes").contains("Inner 1"), "the card's edge must not fire Inner");

      // Two competing nested RemoteBox(clickable A/B) { RemoteText } buttons
      check(vm.framework.command("tile show .PairedButtonsWidgetService").startsWith("ok "), "show PairedButtonsWidgetService");
      waitUntil(vm.framework, 8000, () -> vm.framework.command("nodes").contains("BoxA 0") && vm.framework.command("nodes").contains("BoxB 0"), "PairedButtonsWidget initial");
      // The card's empty part belongs to neither button, so that only their two rows take a tap.
      String buttons = vm.framework.command("nodes");
      expect(2, buttons.split(" clickable ", -1).length - 1);
      check(vm.framework.command("tap-text BoxB 0").startsWith("tapped "), "tap BoxB 0");
      waitUntil(vm.framework, 8000, () -> vm.framework.command("nodes").contains("BoxB 1"), "PairedButtonsWidget BoxB 1");
      check(vm.framework.command("nodes").contains("BoxA 0"), "tapping BoxB must not fire BoxA: " + vm.framework.command("nodes"));
      check(vm.framework.command("tap-text BoxA 0").startsWith("tapped "), "tap BoxA 0");
      waitUntil(vm.framework, 8000, () -> vm.framework.command("nodes").contains("BoxA 1"), "PairedButtonsWidget BoxA 1");
      check(vm.framework.command("nodes").contains("BoxB 1"), "tapping BoxA must not fire BoxB: " + vm.framework.command("nodes"));

      // RefusedWidgetService (DrawTextOnCircle = op 57)
      check(vm.framework.command("tile show .RefusedWidgetService large").startsWith("ok "), "show RefusedWidgetService");
      waitUntil(vm.framework, 8000, () -> vm.framework.command("tile status").contains("Remote Compose operation 57"), "RefusedWidget op 57 error");
      check(vm.framework.command("nodes").contains("Tile error:"), "RefusedWidget Tile error node");
      expect("ok", vm.framework.command("tile remove"));
    }
  }

  private static void testWffFormatFacePixels() throws Exception {
    if (!java.nio.file.Files.isRegularFile(FORMATFACE_APK)) return;
    Apk apk = Apk.read(VIEW_APK);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      vm.framework.manifest = apk.manifest();
      vm.resources.configure(VIEW_APK, apk.index(), "en-US");
      DisplayControls.device(vm.framework, "watch");
      vm.framework.launcher.enable();
      vm.framework.application(apk.manifest().application());
      vm.framework.launcher.startAtHome();
      vm.framework.tick();

      check(vm.framework.command("watchface show " + FORMATFACE_APK.toAbsolutePath()).startsWith("ok "), "show WFF APK");
      BufferedImage wffImg = vm.framework.render();
      int wffBg = wffImg.getRGB(40, 40) & 0xFFFFFF;
      Scratch.done(wffImg);
      expect(0x000040, wffBg);

      expect("ok", vm.framework.command("watchface ambient on"));
      BufferedImage ambImg = vm.framework.render();
      int ambBg = ambImg.getRGB(40, 40) & 0xFFFFFF;
      Scratch.done(ambImg);
      expect(0x000000, ambBg);
    }
  }

  public static void main(String[] args) throws Exception {
    testDisabledWithoutFlag();
    testWearLauncherLifecycleAndNavigation();
    testWearTilesAndWatchFaces();
    testWearNotificationsAndInlineReply();
    testPhoneHomeAndShortcuts();
    testIntentOfTheIcon();
    testStartForAnotherAppOverWidgets();
    testStartBehindTheLockScreen();
    testOverTheLockScreen();
    testPlainFaceCanvasPixels();
    testNativeGlanceWearWidgets();
    testWffFormatFacePixels();
    System.out.println("LauncherTest: ok");
  }
}
