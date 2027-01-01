package dev.apksim.art;

import java.util.EnumSet;
import java.util.HashMap;
import java.util.Map;

import static dev.apksim.art.ArmConfiguration.Field.*;

/**
 * libandroid configuration.h for translated ARM64. The opaque allocation lives entirely in guest
 * memory, as the same 28 words used by native/aconfig.c's AssetManager bridge. Keep the order of
 * qualifier comparisons, locale approximation and density tie breaking in sync with that file.
 */
final class ArmConfiguration {
  private static final int WORDS = 28, BYTES = WORDS * 4;
  private static final int SCRIPT = 22, VARIANT = 23, NUMBERING = 25, COMPUTED = 27;

  // Word, packed field mask, ACONFIGURATION_* change bit. The name is the exact NDK suffix.
  enum Field {
    Mcc(0, 0xffff, 1), Mnc(1, 0xffff, 2), Language(2, 0xffff, 4), Country(3, 0xffff, 4),
    Orientation(4, 255, 128), Touchscreen(5, 255, 8), Density(6, 0xffff, 256),
    Keyboard(7, 255, 16), Navigation(8, 255, 64), KeysHidden(9, 3, 32), NavHidden(9, 12, 32),
    SdkVersion(12, 0xffff, 1024), ScreenSize(14, 15, 2048), ScreenLong(14, 48, 2048),
    LayoutDirection(14, 192, 16384), UiModeType(15, 15, 4096), UiModeNight(15, 48, 4096),
    SmallestScreenWidthDp(16, 0xffff, 8192), ScreenWidthDp(17, 0xffff, 512), ScreenHeightDp(18, 0xffff, 512),
    ScreenRound(19, 3, 32768), GrammaticalGender(21, 3, 131072),
    // The remaining qualifiers have no exported accessor.
    Width(10, 0xffff, 512), Height(11, 0xffff, 512), Minor(13, 0xffff, 1024),
    Wide(20, 3, 65536), Hdr(20, 12, 65536);

    final int word, mask, shift, change;
    Field(int word, int mask, int change) {
      this.word = word;
      this.mask = mask;
      this.shift = Integer.numberOfTrailingZeros(mask);
      this.change = change;
    }
    int get(int[] words) { return (words[word] & mask) >>> shift; }
  }

  private static final Field[] FIELDS = Field.values();
  private static final Map<String, Field> ACCESSORS = new HashMap<>();
  static {
    for (Field field : EnumSet.range(Mcc, GrammaticalGender)) {
      ACCESSORS.put("AConfiguration_get" + field, field);
      // setScreenRound appears in a header but is not exported by libandroid.
      if (field != ScreenRound) ACCESSORS.put("AConfiguration_set" + field, field);
    }
  }

  static ArmImport bind(String name, ArmMemory mem, ArmAssets assets) {
    return switch (name) {
      case "AConfiguration_new" -> (cpu, s) -> {
        long address = mem.allocate(BYTES);
        mem.fill(address, BYTES, 0);
        return address;
      };
      case "AConfiguration_delete" -> (cpu, s) -> {
        if (cpu.x[0] != 0) mem.free(cpu.x[0]);
        return 0;
      };
      case "AConfiguration_copy" -> (cpu, s) -> {
        if (cpu.x[0] != 0 && cpu.x[1] != 0) mem.copy(cpu.x[0], cpu.x[1], BYTES);
        return 0;
      };
      case "AConfiguration_fromAssetManager" -> (cpu, s) -> {
        long address = cpu.x[0];
        if (address != 0) {
          int[] config = assets.configuration(cpu.x[1]);
          if (config == null) mem.fill(address, BYTES, 0);
          else for (int i = 0; i < WORDS; i++) mem.write(address + 4L * i, 4, config[i]);
        }
        return 0;
      };
      case "AConfiguration_diff", "AConfiguration_match", "AConfiguration_isBetterThan" -> (cpu, s) -> {
        if (cpu.x[0] == 0 || cpu.x[1] == 0) return 0;
        int[] a = read(mem, cpu.x[0]), b = read(mem, cpu.x[1]);
        if (name.equals("AConfiguration_diff")) return diff(a, b);
        if (name.equals("AConfiguration_match")) return matches(a, b) ? 1 : 0;
        return better(a, b, cpu.x[2] == 0 ? null : read(mem, cpu.x[2])) ? 1 : 0;
      };
      default -> {
        Field field = ACCESSORS.get(name);
        if (field == null) yield null;
        boolean write = name.startsWith("AConfiguration_set");
        yield (cpu, s) -> access(mem, cpu.x[0], cpu.x[1], field, write);
      }
    };
  }

  private static long access(ArmMemory mem, long config, long arg, Field f, boolean write) {
    long address = config + 4L * f.word;
    int word = config == 0 ? 0 : (int) mem.read(address, 4);
    boolean locale = f == Language || f == Country;
    if (!write) {
      int value = (word & f.mask) >>> f.shift;
      if (!locale) return value;
      if (arg != 0) mem.write(arg, 2, value); // exactly two bytes, without a terminator
    } else if (config != 0) {
      if (locale) {
        arg = arg == 0 || mem.read(arg, 1) == 0 ? 0 : mem.read(arg, 2);
        if (mem.read(config + 4L * COMPUTED, 4) != 0) {
          mem.write(config + 4L * SCRIPT, 4, 0);
          mem.write(config + 4L * COMPUTED, 4, 0);
        }
      }
      mem.write(address, 4, (word & ~f.mask) | (((int) arg << f.shift) & f.mask));
    }
    return 0;
  }

  private static int[] read(ArmMemory mem, long address) {
    int[] result = new int[WORDS];
    for (int i = 0; i < WORDS; i++) result[i] = (int) mem.read(address + 4L * i, 4);
    return result;
  }

  private static int explicitScript(int[] c) { return c[COMPUTED] == 0 ? c[SCRIPT] : 0; }
  private static boolean samePair(int[] a, int[] b, int index) {
    return a[index] == b[index] && a[index + 1] == b[index + 1];
  }

  private static int diff(int[] a, int[] b) {
    int changes = 0;
    for (Field f : FIELDS) if (f.get(a) != f.get(b)) changes |= f.change;
    if (explicitScript(a) != explicitScript(b) || !samePair(a, b, VARIANT) || !samePair(a, b, NUMBERING))
      changes |= Language.change;
    if (a[UiModeType.word] != b[UiModeType.word]) changes |= UiModeType.change;
    return changes;
  }

  private static boolean matches(int[] base, int[] req) {
    for (Field f : FIELDS) {
      int b = f.get(base), r = f.get(req);
      if (b == 0 || b == r) continue;
      switch (f) {
        case Density -> {} // Always scalable.
        case ScreenSize, SmallestScreenWidthDp, ScreenWidthDp, ScreenHeightDp, Width, Height, SdkVersion -> {
          if (b > r) return false;
        }
        case KeysHidden -> { if (b != 1 || r != 3) return false; } // NO also matches SOFT
        case Language, Country -> { if ((b & 255) != 0) return false; }
        default -> { return false; }
      }
    }
    return (base[SCRIPT] & 255) == 0 || (req[SCRIPT] & 255) == 0 || base[SCRIPT] == req[SCRIPT];
  }

  private static int localeScore(int[] c) {
    return ((c[VARIANT] & 255) != 0 ? 4 : 0) + ((explicitScript(c) & 255) != 0 ? 2 : 0)
        + ((c[NUMBERING] & 255) != 0 ? 1 : 0);
  }

  private static boolean betterLocale(int[] a, int[] b, int[] r) {
    if ((Language.get(r) & 255) == 0 || ((Language.get(a) | Language.get(b)) & 255) == 0) return false;
    if (Language.get(a) != Language.get(b))
      return Language.get(a) == Language.get(r) || Language.get(b) != Language.get(r) && (Language.get(a) & 255) != 0;
    if ((Country.get(r) & 255) != 0 && Country.get(a) != Country.get(b))
      return Country.get(a) == Country.get(r) || Country.get(b) != Country.get(r) && (Country.get(a) & 255) != 0;
    if ((r[SCRIPT] & 255) != 0 && (a[SCRIPT] == r[SCRIPT]) != (b[SCRIPT] == r[SCRIPT])) return a[SCRIPT] == r[SCRIPT];
    if (samePair(a, r, VARIANT) != samePair(b, r, VARIANT)) return samePair(a, r, VARIANT);
    return samePair(a, r, NUMBERING) && !samePair(b, r, NUMBERING);
  }

  private static final Field[] SPECIFICITY = {Mcc, Mnc, Language, Country, GrammaticalGender, LayoutDirection,
      SmallestScreenWidthDp, ScreenWidthDp, ScreenHeightDp, ScreenSize, ScreenLong, ScreenRound, Hdr, Wide,
      Orientation, UiModeType, UiModeNight, Touchscreen, KeysHidden, NavHidden, Keyboard, Navigation, Width, Height,
      SdkVersion, Minor};

  private static boolean moreSpecific(int[] a, int[] b) {
    // With no request, density is irrelevant and HDR outranks wide color gamut.
    for (Field f : SPECIFICITY) {
      int mask = f == Language || f == Country ? 255 : 0xffff;
      boolean present = (f.get(a) & mask) != 0;
      if (present != ((f.get(b) & mask) != 0)) return present;
      if (f == Country && localeScore(a) != localeScore(b)) return localeScore(a) > localeScore(b);
    }
    return false;
  }

  private static boolean betterDensity(int a, int b, int req) {
    if (a == 0xfffe || b == 0xfffe) return a == 0xfffe; // DENSITY_ANY
    if (a == 0) a = 160;
    if (b == 0) b = 160;
    if (req == 0 || req == 0xfffe) req = 160;
    // Prefer scaling down between buckets (Android 13 and later).
    return req >= Math.max(a, b) || req > Math.min(a, b) ? a >= b : a < b;
  }

  private static int extent(int[] c, int[] req, Field width, Field height) {
    return (width.get(req) == 0 ? 0 : width.get(c)) + (height.get(req) == 0 ? 0 : height.get(c));
  }

  private static final Field[] REQUESTED = {Mcc, Mnc, Language, GrammaticalGender, LayoutDirection,
      SmallestScreenWidthDp, ScreenWidthDp, ScreenSize, ScreenLong, ScreenRound, Wide, Hdr, Orientation, UiModeType,
      UiModeNight, Density, Touchscreen, KeysHidden, NavHidden, Keyboard, Navigation, Width, SdkVersion, Minor};

  // Android answers whether the first configuration is better, despite the wording in the NDK header.
  private static boolean better(int[] base, int[] test, int[] req) {
    if (req == null) return moreSpecific(base, test);
    for (Field f : REQUESTED) {
      int a = f.get(base), b = f.get(test), r = f.get(req);
      if (f == Language) {
        if (betterLocale(base, test, req)) return true;
      } else if (f == ScreenWidthDp || f == Width) {
        Field height = f == Width ? Height : ScreenHeightDp;
        int delta = extent(base, req, f, height) - extent(test, req, f, height);
        if (delta != 0) return delta > 0;
      } else if (a != b) {
        if (f == SmallestScreenWidthDp) return a > b;
        if (f == Density) return betterDensity(a, b, r);
        if (r == 0) continue;
        if (f == LayoutDirection || f == SdkVersion) return a > b;
        if (f == ScreenSize) {
          int left = a == 0 && r >= 2 ? 2 : a, right = b == 0 && r >= 2 ? 2 : b;
          return left == right ? a != 0 : left > right;
        }
        if (f == KeysHidden && a != 0 && b != 0) {
          if (a == r || b == r) return a == r;
          continue;
        }
        return a != 0;
      }
    }
    return false;
  }
}
