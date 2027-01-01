package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.FileNotFoundException;
import java.io.IOException;

/** Files among an app's resources and assets, as streams, fonts and descriptors. */
final class RawResources {
  private static final String FD = "Landroid/content/res/AssetFileDescriptor;", STREAM = "Ljava/io/InputStream;", VALUE = "Landroid/util/TypedValue;";

  private RawResources() {}

  /** The path in the APK of a resource that is a file. */
  static String path(Vm vm, int id) {
    var value = vm.resources.resolve(id, 0);
    if (value == null || value.type() != 3) throw vm.resources.missing(id);
    return vm.resources.string(value.data());
  }

  static Object call(Vm vm, String method, Obj self, Object[] a) {
    switch (method) {
      case "<init>(Landroid/content/res/AssetManager;" + Configs.METRICS + Configs.CONFIG + ")V" -> { vm.resources.make(self, (Obj) a[0], (Obj) a[1], (Obj) a[2]); return null; }
      case "getValueForDensity(II" + VALUE + "Z)V" -> {
        if ((int) a[1] == 0) return vm.call(self, "getValue", "(I" + VALUE + "Z)V", a[0], a[2], a[3]);
        var before = vm.resources.dense(self, (int) a[1]);
        try { return Themes.invoke(vm, "Landroid/content/res/Resources;", "getValue(I" + VALUE + "Z)V", self, new Object[]{a[0], a[2], a[3]}); }
        finally { vm.resources.leave(before); }
      }
      case "getDrawableForDensity(II)" + Drawables.BASE, "getDrawableForDensity(IILandroid/content/res/Resources$Theme;)" + Drawables.BASE -> {
        Obj theme = a.length > 2 ? (Obj) a[2] : null;
        if ((int) a[1] == 0) return Drawables.load(vm, (int) a[0], theme);
        var before = vm.resources.dense(self, (int) a[1]);
        try { return Drawables.load(vm, (int) a[0], theme); } finally { vm.resources.leave(before); }
      }
      case "getValue(Ljava/lang/String;" + VALUE + "Z)V" -> {
        int id = (int) vm.call(self, "getIdentifier", "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)I", a[0], "string", null);
        if (id == 0) throw Platform.error(vm, "Landroid/content/res/Resources$NotFoundException;", "String resource name " + a[0]);
        return vm.call(self, "getValue", "(I" + VALUE + "Z)V", id, a[1], a[2]);
      }
      case "parseBundleExtras(Landroid/content/res/XmlResourceParser;Landroid/os/Bundle;)V" ->
          { return vm.callStatic("Landroid/content/res/Tags;", "extras", "(Landroid/content/res/Resources;Landroid/content/res/XmlResourceParser;Landroid/os/Bundle;)V", self, a[0], a[1]); }
      case "openRawResource(I)" + STREAM, "openRawResource(I" + VALUE + ")" + STREAM -> {
        Object in = vm.resources.file((int) a[0]);
        if (in == null) throw vm.resources.missing((int) a[0]);
        return in;
      }
      case "getMovie(I)Landroid/graphics/Movie;" -> {
        return vm.callStatic("Landroid/graphics/Movie;", "decodeStream", "(Ljava/io/InputStream;)Landroid/graphics/Movie;", vm.call(self, "openRawResource", "(I)" + STREAM, a[0]));
      }
      case "openRawResourceFd(I)" + FD -> {
        Obj fd;
        try { fd = vm.resources.place((int) a[0]); } catch (IOException e) { throw new Vm.Thrown(e); }
        if (fd == null) throw vm.resources.missing((int) a[0]); // a compressed file has no place in the APK to point at
        return fd;
      }
      case "openFd(Ljava/lang/String;)" + FD -> {
        Obj fd;
        try { fd = vm.resources.placeOfAsset((String) a[0]); } catch (IOException e) { throw new Vm.Thrown(e); }
        if (fd == null) throw new Vm.Thrown(new FileNotFoundException("This file can not be opened as a file descriptor; it is probably compressed"));
        return fd;
      }
      case "getFont(I)Landroid/graphics/Typeface;" -> {
        if (vm.resources.resolve((int) a[0], 0) == null) throw vm.resources.missing("Font resource", (int) a[0]);
        return TextMethods.font(vm, (int) a[0]);
      }
      default -> { return Platform.MISSING; }
    }
  }
}
