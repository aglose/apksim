package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;

/** State a phone's own framework keeps for an app: whose window it is, the bars, the keyboard, the battery and the network. */
public final class DeviceStateTest {
  private static final String VIEW = "Landroid/view/View;", LAYOUT = "Landroid/view/WindowManager$LayoutParams;", SUBTYPE = "Landroid/view/inputmethod/InputMethodSubtype;",
      INFO = "Landroid/view/inputmethod/InputMethodInfo;", TEXT = "Ljava/lang/String;";
  private static Vm vm;
  private static Obj activity;

  private static void expect(Object expected, Object actual) {
    if (!Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }
  private static Object service(String name) { return vm.call(activity, "getSystemService", "(" + TEXT + ")Ljava/lang/Object;", name); }
  private static Obj attributes(Object window) { return (Obj) vm.call(window, "getAttributes", "()" + LAYOUT); }
  private static Object token(Object window) { return ((Lp.Window) attributes(window).data).token; }
  private static void frame() { vm.framework.invalidate(); vm.framework.tick(); }

  private static void windows(Object window) {
    Object mine = token(window), decor = vm.call(window, "getDecorView", "()" + VIEW);
    if (mine == null) throw new AssertionError("a shown window has no token");
    // The activity's token is not that of its window.
    Object viewToken = vm.call(decor, "getWindowToken", "()Landroid/os/IBinder;");
    if (viewToken == null || mine == viewToken) throw new AssertionError("missing or shared window token");

    // Only the system moves a window that is not floating, unless its app asks.
    Obj attributes = attributes(window);
    expect(0, vm.call(attributes, "canPlayMoveAnimation", "()Z"));
    vm.call(attributes, "setCanPlayMoveAnimation", "(Z)V", 1);
    expect(1, vm.call(attributes, "canPlayMoveAnimation", "()Z"));
    expect(0, ((Lp.Window) attributes.data).privateFlags & 0x40);
    vm.call(attributes, "setCanPlayMoveAnimation", "(Z)V", 0);
    expect(0x40, ((Lp.Window) attributes.data).privateFlags & 0x40);

    // New attributes do not take a window from its activity.
    vm.call(window, "setAttributes", "(" + LAYOUT + ")V", vm.construct(LAYOUT));
    expect(mine, token(window));

    Obj dialog = vm.construct("Landroid/app/Dialog;", "(Landroid/content/Context;)V", activity);
    vm.call(dialog, "show", "()V");
    expect(mine, token(vm.call(dialog, "getWindow", "()Landroid/view/Window;")));
    vm.call(dialog, "dismiss", "()V");

    // A window can be added for the activity with it, and a panel, which needs a window under it, cannot.
    Object manager = service("window");
    String add = "(" + VIEW + "Landroid/view/ViewGroup$LayoutParams;)V";
    Obj floating = vm.construct(VIEW, "(Landroid/content/Context;)V", activity), at = vm.construct(LAYOUT, "(IIIII)V", 100, 100, 2, 8, -3);
    ((Lp.Window) at.data).token = mine;
    vm.call(manager, "addView", add, floating, at);
    frame();
    expect(1, vm.call(floating, "isAttachedToWindow", "()Z"));
    vm.call(manager, "removeViewImmediate", "(" + VIEW + ")V", floating);
    ((Lp.Window) at.data).type = 1000;
    try {
      vm.call(manager, "addView", add, floating, at);
      throw new AssertionError("a panel was added on an activity's token");
    } catch (Vm.Thrown e) {
      if (!(e.value instanceof Obj o && o.type.endsWith("BadTokenException;"))) throw e;
    }
  }

  /** What makes the navigation bar's buttons dark on a light background, unless the app says something about the bar. */
  private static void bars(Object window) {
    Object bars = vm.call(window, "getInsetsController", "()Landroid/view/WindowInsetsController;");
    int[][] steps = {{0xff000000, 0}, {0xffffffff, 512}, {0xff202020, 0}, {0xfff0f0f0, 512}};
    for (int[] step : steps) {
      vm.call(window, "setBackgroundDrawable", "(Landroid/graphics/drawable/Drawable;)V", Drawables.vmColor(vm, step[0]));
      expect(step[1], vm.call(bars, "getSystemBarsAppearance", "()I"));
    }
    vm.call(window, "setNavigationBarColor", "(I)V", 0xff00ff00);
    expect(0, vm.call(bars, "getSystemBarsAppearance", "()I"));
    vm.call(window, "setBackgroundDrawable", "(Landroid/graphics/drawable/Drawable;)V", Drawables.vmColor(vm, 0xffffffff));
    expect(0, vm.call(bars, "getSystemBarsAppearance", "()I"));
  }

  private static void keyboard() {
    Object imm = service("input_method");
    // The window itself is served while none of its fields has the focus, and nothing takes text then.
    expect(1, vm.call(imm, "isActive", "()Z"));
    expect(0, vm.call(imm, "isAcceptingText", "()Z"));
    Object keyboard = vm.call(imm, "getCurrentInputMethodInfo", "()" + INFO), layout = vm.call(imm, "getCurrentInputMethodSubtype", "()" + SUBTYPE);
    expect("en_US", vm.call(layout, "getLocale", "()" + TEXT));
    expect("en-US", vm.call(layout, "getLanguageTag", "()" + TEXT));
    expect("keyboard", vm.call(layout, "getMode", "()" + TEXT));
    expect(1, vm.call(keyboard, "getSubtypeCount", "()I"));
    expect(1, vm.call(layout, "isAsciiCapable", "()Z"));
    expect(null, vm.call(imm, "getLastInputMethodSubtype", "()" + SUBTYPE));
    expect(0, ((List<?>) vm.call(imm, "getEnabledInputMethodSubtypeList", "(" + INFO + "Z)Ljava/util/List;", keyboard, 0)).size());
    expect(1, vm.call(layout, "equals", "(Ljava/lang/Object;)Z", vm.call(keyboard, "getSubtypeAt", "(I)" + SUBTYPE, 0)));
    expect(1, ((List<?>) vm.call(imm, "getEnabledInputMethodSubtypeList", "(" + INFO + "Z)Ljava/util/List;", null, 1)).size());
    // Separately obtained descriptors for the same service must work as shortcut keys.
    String pkg = (String) vm.call(keyboard, "getPackageName", "()" + TEXT);
    expect(pkg + ".settings.SettingsActivity", vm.call(keyboard, "getSettingsActivity", "()" + TEXT));
    Map<?, ?> shortcuts = (Map<?, ?>) vm.call(imm, "getShortcutInputMethodsAndSubtypes", "()Ljava/util/Map;");
    expect(1, shortcuts.size());
    expect(List.of(layout), shortcuts.get(keyboard));
    Object enabled = ((List<?>) vm.call(imm, "getEnabledInputMethodList", "()Ljava/util/List;")).get(0);
    expect(List.of(layout), shortcuts.get(enabled));
    expect(vm.call(keyboard, "getId", "()" + TEXT).hashCode(), vm.call(enabled, "hashCode", "()I"));
    Object other = vm.construct(INFO, "(" + TEXT + TEXT + "Ljava/lang/CharSequence;" + TEXT + ")V",
        pkg, pkg + ".Other", "Other", null);
    expect(null, shortcuts.get(other));
    expect(null, vm.call(other, "getSettingsActivity", "()" + TEXT));
    expect(0, vm.call(other, "getSubtypeCount", "()I"));
    expect(List.of(), vm.call(imm, "getEnabledInputMethodSubtypeList", "(" + INFO + "Z)Ljava/util/List;", other, 1));
    Locale original = vm.resources.locale();
    try {
      vm.resources.locale(Locale.FRANCE);
      Map<?, ?> fresh = (Map<?, ?>) vm.call(imm, "getShortcutInputMethodsAndSubtypes", "()Ljava/util/Map;");
      Object french = ((List<?>) fresh.get(keyboard)).get(0);
      expect("fr-FR", vm.call(french, "getLanguageTag", "()" + TEXT));
      expect("en-US", vm.call(((List<?>) shortcuts.get(keyboard)).get(0), "getLanguageTag", "()" + TEXT));
    } finally {
      vm.resources.locale(original);
    }
  }

  /** androidx's text preferences ask for the keyboard while they build their dialog. It comes up with the dialog. */
  private static void dialogKeyboard() {
    Obj dialog = vm.construct("Landroid/app/Dialog;", "(Landroid/content/Context;)V", activity), field = vm.construct("Landroid/widget/EditText;", "(Landroid/content/Context;)V", activity);
    vm.call(dialog, "setContentView", "(" + VIEW + ")V", field);
    vm.call(field, "requestFocus", "()Z");
    Object decor = vm.call(vm.call(dialog, "getWindow", "()Landroid/view/Window;"), "getDecorView", "()" + VIEW);
    vm.call(vm.call(decor, "getWindowInsetsController", "()Landroid/view/WindowInsetsController;"), "show", "(I)V", 8);
    expect(false, vm.framework.ime);
    vm.framework.soft = true; // the screen has a keyboard of its own
    vm.call(dialog, "show", "()V");
    frame();
    expect(true, vm.framework.ime);
    vm.call(dialog, "dismiss", "()V");
    frame();
    expect(false, vm.framework.ime);
    vm.framework.soft = false;
  }

  /** A view in an overlay has a parent, and comes and goes with the view under it: androidx's transitions tag that parent. */
  private static void overlay() {
    String make = "(Landroid/content/Context;)V", parent = "()Landroid/view/ViewParent;", one = "(" + VIEW + ")V";
    Obj host = vm.construct("Landroid/widget/FrameLayout;", make, activity), view = vm.construct(VIEW, make, activity);
    vm.call(activity, "setContentView", one, host);
    vm.call(host, "addView", one, view);
    frame();
    Object overlay = vm.call(host, "getOverlay", "()Landroid/view/ViewGroupOverlay;");
    vm.call(overlay, "add", one, view);
    Object holder = vm.call(view, "getParent", parent);
    if (holder == null || holder == host) throw new AssertionError("the parent in an overlay is " + holder);
    expect(1, vm.isInstance(holder, "Landroid/view/ViewGroup;") ? 1 : 0);
    expect(0, vm.call(host, "getChildCount", "()I"));
    expect(1, vm.call(view, "isAttachedToWindow", "()Z"));
    frame();
    vm.call(activity, "setContentView", one, vm.construct(VIEW, make, activity));
    expect(0, vm.call(view, "isAttachedToWindow", "()Z"));
    vm.call(overlay, "remove", one, view);
    expect(null, vm.call(view, "getParent", parent));
  }

  /** An animation of a property its target lacks is noted in the log, and runs to its end without it. */
  private static void missingProperty() {
    Obj view = vm.construct(VIEW, "(Landroid/content/Context;)V", activity);
    for (float[] values : new float[][] {{0, 1}, {1}}) { // from a start, and from what the property is now
      Object animator = vm.callStatic("Landroid/animation/ObjectAnimator;", "ofFloat", "(Ljava/lang/Object;" + TEXT + "[F)Landroid/animation/ObjectAnimator;", view, "slideFraction", values);
      vm.call(animator, "start", "()V");
      vm.call(animator, "end", "()V");
      expect(0, vm.call(animator, "isRunning", "()Z"));
      vm.call(animator, "setPropertyName", "(" + TEXT + ")V", "translationX");
      vm.call(animator, "start", "()V");
      vm.call(animator, "end", "()V");
      expect(1f, Float.intBitsToFloat((int) vm.call(view, "getTranslationX", "()F")));
    }
    Object known = vm.callStatic("Landroid/animation/ObjectAnimator;", "ofFloat", "(Ljava/lang/Object;" + TEXT + "[F)Landroid/animation/ObjectAnimator;", view, "alpha", new float[] {0, .5f});
    vm.call(known, "start", "()V");
    vm.call(known, "end", "()V");
    expect(.5f, Float.intBitsToFloat((int) vm.call(view, "getAlpha", "()F")));
  }

  private static Object batterySticky() {
    Object filter = vm.construct("Landroid/content/IntentFilter;", "(" + TEXT + ")V", "android.intent.action.BATTERY_CHANGED");
    return vm.call(activity, "registerReceiver", "(Landroid/content/BroadcastReceiver;Landroid/content/IntentFilter;)Landroid/content/Intent;", null, filter);
  }

  /** The broadcast, the manager and the job scheduler describe one full battery on mains. */
  private static void battery() {
    Object sticky = batterySticky(), manager = service("batterymanager");
    java.util.function.ToIntFunction<String> extra = key -> (int) vm.call(sticky, "getIntExtra", "(" + TEXT + "I)I", key, -1);
    expect(5, extra.applyAsInt("status"));
    expect(1, extra.applyAsInt("plugged"));
    expect(0, extra.applyAsInt("android.os.extra.CHARGING_STATUS")); // unspecified on the emulator
    expect(5, extra.applyAsInt("android.os.extra.CAPACITY_LEVEL"));
    Object resources = vm.call(activity, "getResources", "()Landroid/content/res/Resources;");
    int icon = extra.applyAsInt("icon-small");
    expect("stat_sys_battery_charge", vm.call(resources, "getResourceEntryName", "(I)" + TEXT, icon));
    if (vm.call(activity, "getDrawable", "(I)" + Drawables.BASE, icon) == null) throw new AssertionError("missing battery icon");
    expect(1, vm.call(manager, "isCharging", "()Z"));
    expect(extra.applyAsInt("status"), vm.call(manager, "getIntProperty", "(I)I", 6));
    expect(extra.applyAsInt("charge_counter"), vm.call(manager, "getIntProperty", "(I)I", 1));
    expect(100L * extra.applyAsInt("level") / extra.applyAsInt("scale"), vm.call(manager, "getLongProperty", "(I)J", 4));
    expect(10_000, vm.call(manager, "getIntProperty", "(I)I", 2)); // maintenance current, in microamps
    expect(10_000L, vm.call(manager, "getLongProperty", "(I)J", 3));
    expect(Integer.MIN_VALUE, vm.call(manager, "getIntProperty", "(I)I", 5)); // energy counter unavailable
    expect(Long.MIN_VALUE, vm.call(manager, "getLongProperty", "(I)J", 5));

    vm.call(sticky, "putExtra", "(" + TEXT + "I)" + Intents.TYPE, "level", 12);
    for (String method : List.of("sendStickyBroadcast", "removeStickyBroadcast")) {
      try {
        vm.call(activity, method, "(" + Intents.TYPE + ")V", sticky);
        throw new AssertionError("allowed " + method + " for protected battery state");
      } catch (Vm.Thrown e) {
        if (!vm.isInstance(e.value, "Ljava/lang/SecurityException;")) throw e;
      }
      expect(100, vm.call(batterySticky(), "getIntExtra", "(" + TEXT + "I)I", "level", -1));
    }
  }

  private static void network() {
    Object manager = service("connectivity");
    vm.call(manager, "setNetworkPreference", "(I)V", 1);
    expect(-1, vm.call(manager, "getNetworkPreference", "()I"));
    Object mobile = vm.call(manager, "getNetworkInfo", "(I)Landroid/net/NetworkInfo;", 0);
    expect(13, vm.call(mobile, "getSubtype", "()I"));
    Object wifi = vm.call(manager, "getNetworkInfo", "(I)Landroid/net/NetworkInfo;", 1);
    expect(1, vm.call(wifi, "getType", "()I"));
    expect(-1, vm.call(wifi, "getSubtype", "()I")); // TYPE_NONE, as NetworkAgentConfig has it for all but cellular networks
  }

  private static Object roundTrip(Object value) {
    try (Parcels p = new Parcels()) {
      p.writeParcelable(vm, value, 0);
      p.setPosition(0);
      return p.readParcelable(vm, null, vm.type(value));
    }
  }

  private static void sessions() {
    String session = "Landroid/media/MediaSession2;", builder = "Landroid/media/MediaSession2$Builder;";
    Object b = vm.construct(builder, "(" + Contexts.TYPE + ")V", activity);
    vm.call(b, "setId", "(" + TEXT + ")" + builder, "radio");
    Object first = vm.call(b, "build", "()" + session);
    Object token = vm.call(first, "getToken", "()Landroid/media/Session2Token;");
    expect(1, vm.call(token, "equals", "(Ljava/lang/Object;)Z", roundTrip(token)));
    vm.call(first, "setPlaybackActive", "(Z)V", 1);
    expect(1, vm.call(first, "isPlaybackActive", "()Z"));
    try {
      vm.call(b, "build", "()" + session);
      throw new AssertionError("duplicate session ID");
    } catch (Vm.Thrown e) {
      if (!vm.isInstance(e.value, "Ljava/lang/IllegalStateException;")) throw e;
    }
    vm.call(first, "close", "()V");
    Object next = vm.call(b, "build", "()" + session);
    expect(0, vm.call(token, "equals", "(Ljava/lang/Object;)Z", vm.call(next, "getToken", "()Landroid/media/Session2Token;")));
    vm.call(next, "close", "()V");
  }

  private static void classification() {
    String builder = "Landroid/service/autofill/UserData$Builder;";
    Object b = vm.construct(builder, "(" + TEXT + TEXT + TEXT + ")V", "record", "value", "category");
    vm.call(b, "setFieldClassificationAlgorithmForCategory", "(" + TEXT + TEXT + Extras.BUNDLE + ")" + builder,
        "category", "exact", null);
    Object data = roundTrip(vm.call(b, "build", "()Landroid/service/autofill/UserData;"));
    expect("record", vm.call(data, "getId", "()" + TEXT));
    expect("exact", vm.call(data, "getFieldClassificationAlgorithmForCategory", "(" + TEXT + ")" + TEXT, "category"));
    try {
      vm.call(b, "build", "()Landroid/service/autofill/UserData;");
      throw new AssertionError("reused a consumed UserData builder");
    } catch (Vm.Thrown e) {
      if (!vm.isInstance(e.value, "Ljava/lang/IllegalStateException;")) throw e;
    }
  }

  private static void display() {
    Object screen = vm.call(activity, "getDisplay", "()Landroid/view/Display;");
    Object overlay = vm.call(screen, "getOverlaySupport", "()Landroid/hardware/OverlayProperties;");
    expect(0, vm.call(overlay, "isMixedColorSpacesSupported", "()Z"));
    expect(0, vm.call(overlay, "isCombinationSupported", "(II)Z", 1, 0));
    expect(0, ((Object[]) vm.call(overlay, "getLutProperties", "()[Landroid/hardware/LutProperties;")).length);

    String product = "()Landroid/hardware/display/DeviceProductInfo;";
    Object info = vm.call(screen, "getDeviceProductInfo", product);
    if (info == null) throw new AssertionError("missing built-in display product information");
    Object manager = vm.call(vm.framework.app, "getSystemService", "(" + TEXT + ")Ljava/lang/Object;", "display");
    Object primary = vm.call(manager, "getDisplay", "(I)Landroid/view/Display;", 0);
    expect(info, vm.call(primary, "getDeviceProductInfo", product));
    expect(null, vm.call(manager, "getDisplay", "(I)Landroid/view/Display;", 1));
    expect(vm.call(screen, "getName", "()" + TEXT), vm.call(info, "getName", "()" + TEXT));
    expect("APK", vm.call(info, "getManufacturerPnpId", "()" + TEXT));
    expect("1", vm.call(info, "getProductId", "()" + TEXT));
    expect(1, vm.call(info, "getConnectionToSinkType", "()I")); // built in
    expect(-1, vm.call(info, "getModelYear", "()I")); // the EDID gives a manufacture date instead
    expect(2023, vm.call(info, "getManufactureYear", "()I"));
    expect(1, vm.call(info, "getManufactureWeek", "()I"));
    expect(0, vm.call(info, "getVideoInputType", "()I"));
    Object edid = vm.call(info, "getEdidStructureMetadata", "()Landroid/hardware/display/DeviceProductInfo$EdidStructureMetadata;");
    expect(1, vm.call(edid, "getVersion", "()I"));
    expect(4, vm.call(edid, "getRevision", "()I"));
  }

  private static void displayEvents() {
    Object manager = service("display");
    Obj listener = new Obj("Landroid/hardware/display/DisplayManager$DisplayListener;");
    int[] calls = {0};
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("onDisplayChanged(I)V"); }
      public Object call(Vm guest, String key, Object[] args) {
        expect(0, args[1]);
        calls[0]++;
        return null;
      }
    };
    String executor = "Ljava/util/concurrent/Executor;";
    Object main = vm.call(activity, "getMainExecutor", "()" + executor);
    String register = "(" + executor + "J" + listener.type + ")V", unregister = "(" + listener.type + ")V";
    // A half turn leaves the screen size and orientation unchanged.
    vm.call(manager, "registerDisplayListener", register, main, 1L, listener); // added only
    vm.framework.rotation = 2;
    Configs.of(vm).refresh();
    frame();
    expect(0, calls[0]);
    vm.call(manager, "registerDisplayListener", register, main, 4L, listener);
    vm.framework.rotation = 0;
    Configs.of(vm).refresh();
    Configs.of(vm).refresh();
    frame();
    expect(1, calls[0]);
    vm.framework.rotation = 2;
    Configs.of(vm).refresh();
    vm.call(manager, "unregisterDisplayListener", unregister, listener);
    vm.framework.rotation = 0;
    Configs.of(vm).refresh();
    frame();
    expect(1, calls[0]);
  }

  /** A guest's system properties do not change those of the host. */
  private static void properties() {
    String name = "test.guest.property", host = System.getProperty(name);
    expect(null, vm.callStatic("Ljava/lang/System;", "setProperty", "(" + TEXT + TEXT + ")" + TEXT, name, "guest"));
    expect("guest", vm.callStatic("Ljava/lang/System;", "getProperty", "(" + TEXT + ")" + TEXT, name));
    expect(host, System.getProperty(name));
  }

  private static void animationScale() {
    String type = "Landroid/animation/ValueAnimator;";
    try {
      for (float scale : new float[] {0, 0.5f, 2}) {
        vm.framework.animScale = scale;
        expect(Float.floatToIntBits(scale), vm.callStatic(type, "getDurationScale", "()F"));
        expect(scale == 0 ? 0 : 1, vm.callStatic(type, "areAnimatorsEnabled", "()Z"));
        Obj obj = (Obj) vm.callStatic(type, "ofFloat", "([F)" + type, new float[] {0, 1});
        Animators.Value value = (Animators.Value) obj.data;
        value.setDuration(200);
        value.start();
        value.frame(1000);
        if (scale > 0) {
          value.frame(1000 + (long) (scale * 100));
          expect(0.5f, value.overall);
          value.frame(1000 + (long) (scale * 200));
        }
        expect(false, value.isRunning());
        expect(200L, value.getDuration());
      }
    } finally {
      vm.framework.animScale = 1;
    }
  }

  private static void launchIdentity() {
    String build = "Landroid/os/Build;", version = "Landroid/os/Build$VERSION;";
    var identity = new DeviceIdentity(List.of("example.camera=false", "example.camera"),
        List.of("MODEL=first", "model=second=value", "RADIO=fixture", "TIME=1704106800123", "VERSION.MEDIA_PERFORMANCE_CLASS=33",
            "SUPPORTED_ABIS=arm64-v8a, x86_64"), "R5TEST123");
    Vm first = new Vm(List.of(), "fixture"), next = new Vm(List.of(), "fixture");
    identity.initialize(first);
    expect("fixture", first.callStatic(build, "getRadioVersion", "()" + TEXT));
    expect(null, next.callStatic(build, "getRadioVersion", "()" + TEXT));
    expect("second=value", first.callField(build, "MODEL", TEXT));
    expect(1704106800123L, first.callField(build, "TIME", "J"));
    expect(33, first.callField(version, "MEDIA_PERFORMANCE_CLASS", "I"));
    expect("R5TEST123", first.callStatic(build, "getSerial", "()" + TEXT));
    expect(true, Packages.hasFeature(first, "example.camera"));
    ((String[]) first.callField(build, "SUPPORTED_ABIS", "[" + TEXT))[0] = "changed";
    expect(false, Packages.hasFeature(next, "example.camera"));
    expect("unknown", next.callField(build, "SERIAL", TEXT));
    identity.initialize(next);
    expect(List.of("arm64-v8a", "x86_64"), java.util.Arrays.asList((String[]) next.callField(build, "SUPPORTED_ABIS", "[" + TEXT)));
    for (String bad : List.of("MODEL", "SERIAL=abc", "TIME=abc", "VERSION.SDK_INT=1", "VERSION.SDK_INT_FULL=1", "NO_FIELD=1")) {
      try {
        new DeviceIdentity(List.of(), List.of(bad), null);
        throw new AssertionError("accepted " + bad);
      } catch (IllegalArgumentException expected) {}
    }
  }

  public static void main(String[] args) {
    launchIdentity();
    // Each part runs whatever became of the others, so one run names every gap.
    int failed = 0;
    vm = new Vm(List.of(), "fixture");
    expect(0, vm.call(vm.framework.context.instance(Ime.MANAGER), "isActive", "()Z")); // no window yet
    vm.framework.launch("Landroid/app/Activity;");
    frame();
    activity = vm.framework.stack.element().activity;
    Object window = vm.call(activity, "getWindow", "()Landroid/view/Window;");
    for (Runnable part : new Runnable[] {() -> windows(window), () -> bars(window), DeviceStateTest::keyboard, DeviceStateTest::dialogKeyboard, DeviceStateTest::overlay, DeviceStateTest::missingProperty,
        DeviceStateTest::animationScale, DeviceStateTest::battery, DeviceStateTest::network, DeviceStateTest::display,
        DeviceStateTest::displayEvents, DeviceStateTest::sessions, DeviceStateTest::classification, DeviceStateTest::properties}) {
      try { part.run(); }
      catch (Throwable e) { failed++; e.printStackTrace(); }
    }
    if (failed > 0) throw new AssertionError(failed + " parts failed");
    System.out.println("device state checks passed");
  }
}
