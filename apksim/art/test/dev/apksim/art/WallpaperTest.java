package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/** The default picture is public. Setting an image grants no access to its pixels. */
public final class WallpaperTest {
  private static final String LISTENER = "Landroid/app/WallpaperManager$OnColorsChangedListener;", COLORS = "Landroid/app/WallpaperColors;";
  private static final String SET = "(" + Bitmaps.TYPE + Geometry.RECT + "ZI)I";

  private static void expect(Object expected, Object got) {
    if (!Objects.equals(expected, got)) throw new AssertionError("expected " + expected + ", got " + got);
  }

  private static void fails(Class<?> type, Runnable action) {
    try { action.run(); throw new AssertionError("expected " + type); }
    catch (Vm.Thrown t) { if (!type.isInstance(t.value)) throw t; }
  }

  private static int color(Vm vm, Object colors) {
    return (int) vm.call(vm.call(colors, "getPrimaryColor", "()Landroid/graphics/Color;"), "toArgb", "()I");
  }

  private static int pixel(Vm vm, Object drawable) {
    return (int) vm.call(vm.call(drawable, "getBitmap", "()" + Bitmaps.TYPE), "getPixel", "(II)I", 0, 0);
  }

  public static void main(String[] args) throws Exception {
    Path apk = Path.of("testapks/view-fixture/view-fixture.apk");
    var manifest = Apk.read(apk).manifest();
    Vm vm = new Vm(List.of(), manifest.packageName());
    vm.networkAllowed = vm.network = false;
    vm.resources.configure(apk, "en-US");
    Framework app = vm.framework;
    app.manifest = manifest;
    app.launch(Framework.ACTIVITY);
    Object activity = app.stack.element().activity;
    Object manager = vm.call(activity, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "wallpaper");
    expect(manager, vm.callStatic(Wallpaper.TYPE, "getInstance", "(Landroid/content/Context;)" + Wallpaper.TYPE, app.app));
    expect(1, vm.call(manager, "isWallpaperSupported", "()Z"));
    expect(1, vm.call(manager, "isSetWallpaperAllowed", "()Z"));
    for (String name : List.of("getDrawable", "getFastDrawable", "peekDrawable", "peekFastDrawable"))
      fails(SecurityException.class, () -> vm.call(manager, name, "()" + Drawables.BASE));
    fails(SecurityException.class, () -> vm.call(manager, "getWallpaperFile", "(I)" + Descriptors.PFD, 1));
    fails(SecurityException.class, () -> vm.call(activity, "getWallpaper", "()" + Drawables.BASE));
    fails(SecurityException.class, () -> vm.call(app.app, "clearWallpaper", "()V"));
    fails(SecurityException.class, () -> vm.call(manager, "suggestDesiredDimensions", "(II)V", 2200, 2300));
    expect(Math.max(app.width, app.height), vm.call(activity, "getWallpaperDesiredMinimumWidth", "()I"));
    String crop = "(IIZFF)" + Drawables.BASE;
    Object first = vm.call(manager, "getBuiltInDrawable", crop, 32, 24, 0, 0, 0);
    expect(32, vm.call(first, "getIntrinsicWidth", "()I"));
    expect(24, vm.call(first, "getIntrinsicHeight", "()I"));
    int start = pixel(vm, first);
    Object last = vm.call(manager, "getBuiltInDrawable", crop, 32, 24, 0, Gfx.bits(1), Gfx.bits(1));
    if (start == pixel(vm, last)) throw new AssertionError("ignored crop alignment");
    for (String permission : List.of("SET_WALLPAPER", "SET_WALLPAPER_HINTS", "MANAGE_EXTERNAL_STORAGE", "READ_MEDIA_IMAGES", "READ_EXTERNAL_STORAGE")) {
      manifest.startTag("uses-permission", Map.of("android:name", "android.permission." + permission));
      manifest.endTag("uses-permission");
    }
    app.context.permissions.installGrants(); // media permissions do not grant wallpaper reads
    vm.call(manager, "suggestDesiredDimensions", "(II)V", 2200, 2300);
    expect(2200, vm.call(app.app, "getWallpaperDesiredMinimumWidth", "()I"));
    expect(2300, vm.call(manager, "getDesiredMinimumHeight", "()I"));
    String action = "android.intent.action.WALLPAPER_CHANGED";
    List<Object> broadcasts = new ArrayList<>();
    Obj receiver = new Obj(Broadcasts.TYPE);
    receiver.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onReceive("); }
      public Object call(Vm guest, String key, Object[] words) {
        broadcasts.add(guest.call(words[2], "getAction", "()Ljava/lang/String;"));
        return null;
      }
    };
    vm.call(activity, "registerReceiver", "(" + Broadcasts.TYPE + IntentFilters.TYPE + ")" + Intents.TYPE,
        receiver, vm.construct(IntentFilters.TYPE, "(Ljava/lang/String;)V", action));
    List<Integer> events = new ArrayList<>();
    Obj listener = new Obj(LISTENER);
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("onColorsChanged(" + COLORS + "I)V"); }
      public Object call(Vm guest, String key, Object[] words) {
        events.add((int) words[2]);
        events.add(color(guest, words[1]));
        return null;
      }
    };
    vm.call(manager, "addOnColorsChangedListener", "(" + LISTENER + "Landroid/os/Handler;)V", listener, null);
    int red = 0xffaa1122, blue = 0xff2233aa;
    Obj bitmap = Bitmaps.peer(vm, new Bitmaps.Pixels(2, 1));
    vm.call(bitmap, "eraseColor", "(I)V", red);
    vm.call(bitmap, "setPixel", "(III)V", 1, 0, blue);
    Object both = vm.call(manager, "setBitmap", SET, bitmap, Geometry.rect(vm, 1, 0, 2, 1), 0, 3);
    vm.call(bitmap, "eraseColor", "(I)V", red);
    expect(List.of(), events);
    expect(List.of(), broadcasts);
    app.tick();
    expect(List.of(action), broadcasts);
    vm.call(activity, "unregisterReceiver", "(" + Broadcasts.TYPE + ")V", receiver);
    expect(List.of(3, blue), events);
    expect(both, vm.call(manager, "getWallpaperId", "(I)I", 1));
    expect(-1, vm.call(manager, "getWallpaperId", "(I)I", 2));
    expect(blue, color(vm, vm.call(manager, "getWallpaperColors", "(I)" + COLORS, 2)));
    fails(SecurityException.class, () -> vm.call(app.app, "getWallpaper", "()" + Drawables.BASE));
    fails(IllegalArgumentException.class, () -> vm.call(manager, "getWallpaperColors", "(I)" + COLORS, 3));
    fails(IllegalArgumentException.class, () -> vm.call(manager, "setBitmap", SET, bitmap, Geometry.rect(vm, 0, 0, 0, 1), 0, 1));
    fails(IOException.class, () -> vm.call(manager, "setStream", "(Ljava/io/InputStream;)V", new ByteArrayInputStream(new byte[0])));
    expect(both, vm.call(manager, "getWallpaperId", "(I)I", 1));
    Object onlyHome = vm.call(manager, "setBitmap", SET, bitmap, null, 1, 1);
    if (both.equals(onlyHome)) throw new AssertionError("reused wallpaper id");
    vm.call(manager, "removeOnColorsChangedListener", "(" + LISTENER + ")V", listener);
    app.tick();
    expect(List.of(3, blue), events);
    expect(both, vm.call(manager, "getWallpaperId", "(I)I", 2));
    expect(red, color(vm, vm.call(manager, "getWallpaperColors", "(I)" + COLORS, 1)));
    app.context.specialAccess(AndroidContext.MANAGE_FILES, true);
    expect(red, pixel(vm, vm.call(activity, "getWallpaper", "()" + Drawables.BASE)));
    expect(blue, pixel(vm, vm.call(manager, "getDrawable", "(I)" + Drawables.BASE, 2)));
    Obj file = (Obj) vm.call(manager, "getWallpaperFile", "(I)" + Descriptors.PFD, 2);
    try (var in = Descriptors.hostInputStream(vm, file)) {
      vm.call(app.app, "setWallpaper", "(Ljava/io/InputStream;)V", new ByteArrayInputStream(in.readAllBytes()));
    }
    expect(blue, pixel(vm, vm.call(manager, "getFastDrawable", "()" + Drawables.BASE)));
    app.context.specialAccess(AndroidContext.MANAGE_FILES, false);
    fails(SecurityException.class, () -> vm.call(manager, "getDrawable", "()" + Drawables.BASE));
    manifest.startTag("uses-sdk", Map.of("android:targetSdkVersion", "33"));
    manifest.endTag("uses-sdk");
    expect(start, pixel(vm, vm.call(manager, "getDrawable", "()" + Drawables.BASE)));
    int res = vm.resources.identifier("plain", "drawable", manifest.packageName());
    vm.call(manager, "setResource", "(II)I", res, 2);
    expect(1, vm.call(manager, "hasResourceWallpaper", "(I)Z", res));
    vm.call(manager, "clear", "(I)V", 2);
    expect(0, vm.call(manager, "hasResourceWallpaper", "(I)Z", res));
    expect(blue, color(vm, vm.call(manager, "getWallpaperColors", "(I)" + COLORS, 2)));
    vm.call(activity, "clearWallpaper", "()V");
    expect(-1, vm.call(manager, "getWallpaperId", "(I)I", 2));
    Object factory = vm.call(manager, "getWallpaperColors", "(I)" + COLORS, 1);
    if (color(vm, factory) == blue) throw new AssertionError("clear retained custom colors");
    System.out.println("Wallpaper permissions, crops, callbacks and home/lock images passed");
  }
}
