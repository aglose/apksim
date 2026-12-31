package dev.apksim.art;

import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.Locale;

/**
 * The qualifiers of one resource configuration, or what the device asks for. The rules are those of "Providing
 * resources": what contradicts the device is out, then the qualifiers decide in their documented order.
 */
record ResConfig(int mcc, int mnc, String language, String region, String script, int orientation, int touchscreen, int density,
    int keyboard, int navigation, int input, int gender, int screenWidth, int screenHeight, int sdk, int layout, int uiMode, int smallest, int widthDp,
    int heightDp, int layout2, int color) {
  private static final int ANY = 0xfffe;

  static ResConfig read(ByteBuffer t, int at) {
    int length = t.getInt(at);
    if (length < 28 || length > 256) throw new IllegalArgumentException("invalid resource configuration");
    String script = "";
    if (length >= 40 && t.get(at + 36) != 0) {
      byte[] b = new byte[4];
      for (int i = 0; i < 4; i++) b[i] = t.get(at + 36 + i);
      script = new String(b, StandardCharsets.ISO_8859_1);
    }
    return new ResConfig(u16(t, at + 4), u16(t, at + 6), code(t, at + 8, 'a'), code(t, at + 10, '0'), script, u8(t, at + 12), u8(t, at + 13),
        u16(t, at + 14), u8(t, at + 16), u8(t, at + 17), u8(t, at + 18), u8(t, at + 19) & 3, u16(t, at + 20), u16(t, at + 22), u16(t, at + 24),
        length > 28 ? u8(t, at + 28) : 0, length > 29 ? u8(t, at + 29) : 0, length > 31 ? u16(t, at + 30) : 0, length > 33 ? u16(t, at + 32) : 0,
        length > 35 ? u16(t, at + 34) : 0, length > 48 ? u8(t, at + 48) : 0, length > 49 ? u8(t, at + 49) : 0);
  }

  private static int u8(ByteBuffer t, int at) { return t.get(at) & 255; }
  private static int u16(ByteBuffer t, int at) { return t.getShort(at) & 0xffff; }

  /** Two letters, or three letters or digits packed in fifteen bits. */
  private static String code(ByteBuffer t, int at, char base) {
    int a = u8(t, at), b = u8(t, at + 1);
    if (a == 0) return "";
    if ((a & 0x80) == 0) return "" + (char) a + (char) b;
    return "" + (char) (base + (b & 31)) + (char) (base + ((b & 0xe0) >> 5 | (a & 3) << 3)) + (char) (base + ((a & 0x7c) >> 2));
  }

  static ResConfig of(Locale locale, int orientation, int touchscreen, int density, int keyboard, int navigation, int input, int screenWidth, int screenHeight,
      int layout, int uiMode, int smallest, int widthDp, int heightDp, int color, int mcc, int mnc) {
    return new ResConfig(mcc, mnc, modern(locale.getLanguage()), locale.getCountry(), locale.getScript(), orientation, touchscreen, density, keyboard, navigation,
        input, 0, screenWidth, screenHeight, 37, layout, uiMode, smallest, widthDp, heightDp, 1, color);
  }

  private static String modern(String language) {
    return switch (language) { case "iw" -> "he"; case "in" -> "id"; case "ji" -> "yi"; case "tl" -> "fil"; default -> language; };
  }

  /** The script a locale is written in where the language alone does not say it. */
  private static String script(String language, String region, String script) {
    if (!script.isEmpty()) return script;
    return switch (language) {
      case "zh" -> switch (region) { case "TW", "HK", "MO" -> "Hant"; default -> "Hans"; };
      case "sr" -> region.equals("ME") ? "Latn" : "Cyrl";
      case "pa" -> region.equals("PK") ? "Arab" : "Guru";
      case "uz" -> region.equals("AF") ? "Arab" : "Latn";
      case "az" -> region.equals("IR") ? "Arab" : "Latn";
      default -> "";
    };
  }

  private static boolean fits(int own, int wanted, int mask) { return (own & mask) == 0 || (own & mask) == (wanted & mask); }

  boolean matches(ResConfig device) {
    if (mcc != 0 && mcc != device.mcc || mnc != 0 && mnc != device.mnc) return false;
    if (!language.isEmpty() && (!modern(language).equals(device.language)
        || !script(modern(language), region, script).equals(script(device.language, device.region, device.script)))) return false;
    if (language.isEmpty() && !region.isEmpty() && !region.equals(device.region)) return false;
    if (gender != 0 && gender != device.gender) return false;
    if (!fits(layout, device.layout, 0xc0) || (layout & 15) > (device.layout & 15) || !fits(layout, device.layout, 0x30)) return false;
    if (!fits(layout2, device.layout2, 3) || !fits(color, device.color, 3) || !fits(color, device.color, 12)) return false;
    if (!fits(uiMode, device.uiMode, 15) || !fits(uiMode, device.uiMode, 48)) return false;
    if (smallest > device.smallest || widthDp > device.widthDp || heightDp > device.heightDp) return false;
    if (orientation != 0 && orientation != device.orientation || touchscreen != 0 && touchscreen != device.touchscreen) return false;
    int hidden = input & 3, deviceHidden = device.input & 3;
    if (hidden != 0 && hidden != deviceHidden && !(hidden == 1 && deviceHidden == 3)) return false; // a soft keyboard counts as exposed keys
    if (!fits(input, device.input, 12) || keyboard != 0 && keyboard != device.keyboard || navigation != 0 && navigation != device.navigation) return false;
    return screenWidth <= device.screenWidth && screenHeight <= device.screenHeight && sdk <= device.sdk;
  }

  /** How near a matching locale is: its region, no region, another one. Unqualified text is US English to an English reader. */
  private int nearness(ResConfig device) {
    if (language.isEmpty()) return device.language.equals("en") && !british(device.region) ? 2 : 0;
    if (region.equals(device.region) && !region.isEmpty()) return 5;
    if (region.isEmpty()) return 4;
    if (device.language.equals("en")) return british(region) == british(device.region) ? 3 : 1;
    if (device.language.equals("es") || device.language.equals("pt")) return american(region) == american(device.region) ? 3 : 1;
    return 2;
  }
  // The regions whose parent locale is en-001 rather than en, and those of es-419.
  private static boolean british(String region) { return !region.isEmpty() && !region.matches("US|PR|GU|AS|VI|UM|MP|PH|MH"); }
  private static boolean american(String region) { return region.matches("419|MX|AR|CO|CL|PE|VE|EC|GT|CU|BO|DO|HN|PY|SV|NI|CR|PA|UY|PR|US|BR"); }

  /** Whether this one, which matches, is chosen over another that does. */
  boolean better(ResConfig o, ResConfig device) {
    if (mcc != o.mcc) return mcc != 0;
    if (mnc != o.mnc) return mnc != 0;
    int near = Integer.compare(nearness(device), o.nearness(device));
    if (near != 0) return near > 0;
    if (gender != o.gender) return gender != 0;
    if (((layout ^ o.layout) & 0xc0) != 0) return (layout & 0xc0) != 0;
    if (smallest != o.smallest) return smallest > o.smallest;
    if (widthDp != o.widthDp || heightDp != o.heightDp) {
      // The one closer to the screen on both sides together.
      int own = device.widthDp - widthDp + device.heightDp - heightDp, other = device.widthDp - o.widthDp + device.heightDp - o.heightDp;
      if (own != other) return own < other;
    }
    int size = layout & 15, otherSize = o.layout & 15;
    if (size != otherSize) {
      // On a normal or larger screen "undefined" stands for normal, so it beats small.
      boolean usual = (device.layout & 15) >= 2;
      int own = usual && size == 0 ? 2 : size, other = usual && otherSize == 0 ? 2 : otherSize;
      return own == other ? size != 0 : own > other;
    }
    if (((layout ^ o.layout) & 0x30) != 0) return (layout & 0x30) != 0;
    if (((layout2 ^ o.layout2) & 3) != 0) return (layout2 & 3) != 0;
    if (((color ^ o.color) & 3) != 0) return (color & 3) != 0;
    if (((color ^ o.color) & 12) != 0) return (color & 12) != 0;
    if (orientation != o.orientation) return orientation != 0;
    if (((uiMode ^ o.uiMode) & 15) != 0) return (uiMode & 15) != 0;
    if (((uiMode ^ o.uiMode) & 48) != 0) return (uiMode & 48) != 0;
    if (density != o.density) {
      int own = density == 0 ? 160 : density, other = o.density == 0 ? 160 : o.density;
      if (own == ANY) return true;
      if (other == ANY) return false;
      if (own != other) return closer(own, other, device.density);
    }
    if (touchscreen != o.touchscreen) return touchscreen != 0;
    if (((input ^ o.input) & 3) != 0) {
      if ((input & 3) == 0) return false;
      return (o.input & 3) == 0 || (input & 3) == (device.input & 3);
    }
    if (((input ^ o.input) & 12) != 0) return (input & 12) != 0;
    if (keyboard != o.keyboard) return keyboard != 0;
    if (navigation != o.navigation) return navigation != 0;
    if (screenWidth != o.screenWidth || screenHeight != o.screenHeight) return screenWidth + screenHeight > o.screenWidth + o.screenHeight;
    return sdk > o.sdk;
  }

  /** Scaling down looks better than scaling up, unless it is much further. */
  private static boolean closer(int own, int other, int wanted) {
    int high = Math.max(own, other), low = Math.min(own, other);
    boolean chooseLow = low >= wanted || high > wanted && (2 * low - wanted) * (long) high > (long) wanted * wanted;
    return chooseLow ? own == low : own == high;
  }
}
