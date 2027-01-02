package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.Objects;

/** android.util classes that touch files, resources or the log. {@link Lib} has the plain ones. */
final class Utils {
  private static final String S = "Ljava/lang/String;", U = "Landroid/util/", METRICS = Configs.METRICS, FILE = "Ljava/io/File;",
      IN = "Ljava/io/FileInputStream;", OUT = "Ljava/io/FileOutputStream;", THROWN = "Ljava/lang/Throwable;";

  private static final String FAILURE = "Lorg/xmlpull/v1/XmlPullParserException;";

  private Utils() {}

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    return switch (owner) {
      case U + "TypedValue;" -> value(vm, method, self, a);
      case U + "StateSet;" -> states(method, a);
      case U + "Log;" -> log(vm, method, a);
      case U + "LogPrinter;" -> {
        if (method.startsWith("<init>(I")) { Beans.set(self, "priority", a[0]); Beans.set(self, "tag", a[1]); yield null; }
        yield method.equals("println(" + S + ")V")
            ? discard(vm.callStatic(U + "Log;", "println", "(I" + S + S + ")I", self.fields.get("priority"), self.fields.get("tag"), a[0])) : Platform.MISSING;
      }
      // Reports a forgotten close() to StrictMode, which only writes to a developer's log.
      case U + "CloseGuard;" -> switch (method) { case "<init>()V", "open(" + S + ")V", "close()V", "warnIfOpen()V" -> null; default -> Platform.MISSING; };
      case U + "EventLog;" -> method.startsWith("writeEvent(") ? 0 : switch (method) { // the binary event buffer, which apps cannot read
        case "getTagName(I)" + S -> null;
        case "getTagCode(" + S + ")I" -> -1;
        case "readEvents([ILjava/util/Collection;)V" -> null;
        default -> Platform.MISSING;
      };
      case U + "TimeUtils;" -> times(vm, method, a);
      case U + "DebugUtils;" -> method.equals("isObjectSelected(Ljava/lang/Object;)Z") ? 0 : Platform.MISSING;
      case FAILURE -> switch (method) { // the constructors and the rest are any exception's (Errors)
        case "getLineNumber()I" -> self.fields == null ? -1 : self.fields.getOrDefault("line", -1);
        case "getColumnNumber()I" -> self.fields == null ? -1 : self.fields.getOrDefault("column", -1);
        case "getDetail()" + THROWN -> vm.call(self, "getCause", "()" + THROWN);
        default -> Platform.MISSING;
      };
      default -> Platform.MISSING;
    };
  }

  private static Object discard(Object ignored) { return null; }

  private static Object log(Vm vm, String method, Object[] a) {
    if (method.startsWith("wtf(")) { // printed as an assertion failure; the app goes on, as in a user build
      return vm.callStatic(U + "Log;", "e", "(" + S + S + THROWN + ")I", a[0], a[1] instanceof String text ? text : "", a.length == 3 ? a[2] : a[1] instanceof String ? null : a[1]);
    }
    if (method.equals("println(I" + S + S + ")I")) {
      String level = switch ((int) a[0]) { case 2 -> "v"; case 3 -> "d"; case 4 -> "i"; case 5 -> "w"; default -> "e"; };
      return vm.callStatic(U + "Log;", level, "(" + S + S + ")I", a[1], a[2]);
    }
    return Platform.MISSING;
  }

  private static Obj file(Vm vm, String path) {
    Obj file = vm.allocate(FILE);
    vm.call(file, "<init>", "(" + S + ")V", path);
    return file;
  }

  private static Obj open(Vm vm, String type, Object file) {
    Obj stream = vm.allocate(type);
    vm.call(stream, "<init>", "(" + FILE + ")V", file);
    return stream;
  }

  // TypedValue

  private static final float[] RADIX = {0x1p-8f, 0x1p-15f, 0x1p-23f, 0x1p-31f};
  private static final String[] UNITS = {"px", "dip", "sp", "pt", "in", "mm"}, FRACTIONS = {"%", "%p"};

  static float complex(int data) { return (data & 0xffffff00) * RADIX[data >> 4 & 3]; }

  private static float pixels(Vm vm, float value, int unit, Object metrics) {
    if (unit == 2) return Resources.Units.font(value, metric(vm, metrics, "density"), metric(vm, metrics, "scaledDensity"), false);
    return value * scale(vm, unit, metrics);
  }

  /** Pixels of one unit on a display. */
  private static float scale(Vm vm, int unit, Object metrics) {
    return switch (unit) {
      case 0 -> 1;
      case 1 -> metric(vm, metrics, "density");
      case 3 -> metric(vm, metrics, "xdpi") * (1f / 72);
      case 4 -> metric(vm, metrics, "xdpi");
      case 5 -> metric(vm, metrics, "xdpi") * (1f / 25.4f);
      default -> 0;
    };
  }

  private static float metric(Vm vm, Object metrics, String name) {
    return Float.intBitsToFloat((int) vm.get(dev.apksim.dex.DexFile.fieldRef(METRICS, "F", name), Objects.requireNonNull(metrics)));
  }

  private static int bits(float value) { return Float.floatToRawIntBits(value); }
  private static float real(Object bits) { return Float.intBitsToFloat((int) bits); }

  private static int size(float px) {
    int size = (int) (px >= 0 ? px + .5f : px - .5f);
    return size != 0 ? size : px == 0 ? 0 : px > 0 ? 1 : -1;
  }

  private static Object value(Vm vm, String method, Obj self, Object[] a) {
    String name = method.substring(0, method.indexOf('('));
    if (method.startsWith("complexTo")) {
      int data = (int) a[0];
      return switch (name) {
        case "complexToFloat" -> bits(complex(data));
        case "complexToFraction" -> bits(complex(data) * real(a[(data & 15) == 1 ? 2 : 1]));
        case "complexToDimension" -> bits(pixels(vm, complex(data), data & 15, a[1]));
        case "complexToDimensionPixelOffset" -> (int) (pixels(vm, complex(data), data & 15, a[1]));
        case "complexToDimensionPixelSize" -> size(pixels(vm, complex(data), data & 15, a[1]));
        default -> Platform.MISSING;
      };
    }
    switch (method) {
      case "applyDimension(IF" + METRICS + ")F", "convertDimensionToPixels(IF" + METRICS + ")F" -> { 
        // Points and millimetres are multiplied in this order on a phone, which shows in the last digit.
        if ((int) a[0] == 3 || (int) a[0] == 5) return bits(real(a[1]) * metric(vm, a[2], "xdpi") * (1f / ((int) a[0] == 3 ? 72 : 25.4f)));
        return bits(pixels(vm, real(a[1]), (int) a[0], a[2]));
      }
      case "deriveDimension(IF" + METRICS + ")F", "convertPixelsToDimension(IF" + METRICS + ")F" -> {
        if ((int) a[0] == 2) return bits(Resources.Units.font(real(a[1]), metric(vm, a[2], "density"), metric(vm, a[2], "scaledDensity"), true));
        float one = scale(vm, (int) a[0], a[2]);
        return bits(real(a[1]) == 0 || one == 0 ? 0 : real(a[1]) / one);
      }
      case "coerceToString(II)" + S -> { return text((int) a[0], (int) a[1]); }
      default -> {}
    }
    if (self == null || self.fields == null) return Platform.MISSING;
    int type = (int) self.fields.getOrDefault("type", 0), data = (int) self.fields.getOrDefault("data", 0);
    return switch (method) {
      case "getFraction(FF)F" -> bits(complex(data) * real(a[(data & 15) == 1 ? 1 : 0]));
      case "getFloat()F" -> data;
      case "getDimension(" + METRICS + ")F" -> bits(pixels(vm, complex(data), data & 15, a[0]));
      case "getComplexUnit()I" -> data & 15;
      case "isColorType()Z" -> type >= 28 && type <= 31 ? 1 : 0;
      case "setTo(" + U + "TypedValue;)V" -> { self.fields.clear(); self.fields.putAll(((Obj) a[0]).fields); yield null; }
      case "coerceToString()Ljava/lang/CharSequence;" -> type == 3 ? self.fields.get("string") : text(type, data);
      case "toString()" + S -> "TypedValue{t=0x" + Integer.toHexString(type) + "/d=0x" + Integer.toHexString(data)
          + (type == 3 ? " \"" + self.fields.get("string") + "\"" : "")
          + ((int) self.fields.getOrDefault("assetCookie", 0) != 0 ? " a=" + self.fields.get("assetCookie") : "")
          + ((int) self.fields.getOrDefault("resourceId", 0) != 0 ? " r=0x" + Integer.toHexString((int) self.fields.get("resourceId")) : "") + "}";
      default -> Platform.MISSING;
    };
  }

  private static String text(int type, int data) {
    return switch (type) {
      case 0 -> null;
      case 1 -> "@" + data;
      case 2 -> "?" + data;
      case 4 -> Float.toString(Float.intBitsToFloat(data));
      case 5 -> complex(data) + UNITS[data & 15];
      case 6 -> complex(data) * 100 + FRACTIONS[data & 15];
      case 17 -> "0x" + Integer.toHexString(data);
      case 18 -> data != 0 ? "true" : "false";
      case 28, 29, 30, 31 -> "#" + Integer.toHexString(data);
      default -> type >= 16 && type <= 31 ? Integer.toString(data) : null;
    };
  }

  // StateSet

  static boolean matches(int[] spec, int[] states) {
    if (states == null) return spec == null || spec.length == 0 || spec[0] == 0;
    for (int wanted : spec) {
      if (wanted == 0) return true;
      boolean found = false;
      for (int state : states) {
        if (state == 0) break;
        found |= state == Math.abs(wanted);
      }
      if (found != wanted > 0) return false;
    }
    return true;
  }

  private static Object states(String method, Object[] a) {
    return switch (method) {
      case "stateSetMatches([I[I)Z" -> matches((int[]) a[0], (int[]) a[1]) ? 1 : 0;
      case "stateSetMatches([II)Z" -> {
        for (int wanted : (int[]) a[0]) {
          if (wanted == 0) break;
          if ((wanted > 0) != ((int) a[1] == Math.abs(wanted))) yield 0;
        }
        yield 1;
      }
      case "isWildCard([I)Z" -> ((int[]) a[0]).length == 0 || ((int[]) a[0])[0] == 0 ? 1 : 0;
      default -> Platform.MISSING;
    };
  }

  // TimeUtils

  private static Object times(Vm vm, String method, Object[] a) {
    return switch (method) {
      case "getTimeZoneDatabaseVersion()" + S -> java.time.zone.ZoneRulesProvider.getVersions("UTC").lastEntry().getKey();
      case "isTimeBetween(Ljava/time/LocalTime;Ljava/time/LocalTime;Ljava/time/LocalTime;)Z" -> {
        var now = (java.time.LocalTime) Interpreter.identity(a[0]);
        var from = (java.time.LocalTime) Interpreter.identity(a[1]);
        var to = (java.time.LocalTime) Interpreter.identity(a[2]);
        yield (from.isAfter(to) ? !now.isBefore(from) || now.isBefore(to) : !now.isBefore(from) && now.isBefore(to)) ? 1 : 0;
      }
      default -> Platform.MISSING;
    };
  }

  static Object eventNames(Vm vm) {
    String[] names = {"START_DOCUMENT", "END_DOCUMENT", "START_TAG", "END_TAG", "TEXT", "CDSECT", "ENTITY_REF", "IGNORABLE_WHITESPACE",
        "PROCESSING_INSTRUCTION", "COMMENT", "DOCDECL"};
    Object out = Interpreter.newArray(vm, "[Ljava/lang/String;", names.length);
    for (int i = 0; i < names.length; i++) Interpreter.arrayPut(vm, out, i, names[i]);
    return out;
  }
}
