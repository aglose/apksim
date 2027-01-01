package dev.apksim.art;

import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/**
 * The qualifiers of one resource configuration, or what the device asks for. The rules are those of "Providing
 * resources", as AOSP has them: what contradicts the device is out, then the qualifiers decide in their order (better).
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

  /** The script a locale is written in where the language alone does not say it, from AOSP's LocaleDataLookup.cpp. */
  private static String script(String language, String region, String script) {
    if (!script.isEmpty()) return script;
    return switch (language) {
      case "zh" -> switch (region) {
        case "AU", "BN", "GB", "GF", "HK", "ID", "MO", "PA", "PF", "PH", "SR", "TH", "TW", "US", "VN" -> "Hant";
        default -> "Hans";
      };
      case "sr" -> switch (region) { case "ME", "RO", "TR" -> "Latn"; default -> "Cyrl"; };
      case "pa" -> region.equals("PK") ? "Arab" : "Guru";
      case "uz" -> switch (region) { case "AF" -> "Arab"; case "CN" -> "Cyrl"; default -> "Latn"; };
      case "az" -> switch (region) { case "IQ", "IR" -> "Arab"; case "RU" -> "Cyrl"; default -> "Latn"; };
      case "kk" -> switch (region) { case "AF", "CN", "IR", "MN" -> "Arab"; default -> "Cyrl"; };
      case "ky" -> switch (region) { case "CN" -> "Arab"; case "TR" -> "Latn"; default -> "Cyrl"; };
      case "ku" -> switch (region) { case "IQ", "IR", "LB" -> "Arab"; case "AM", "AZ", "GE", "TM" -> "Cyrl"; default -> "Latn"; };
      case "mn" -> region.equals("CN") ? "Mong" : "Cyrl";
      case "ms" -> region.equals("CC") ? "Arab" : "Latn";
      case "ha" -> switch (region) { case "CM", "SD" -> "Arab"; default -> "Latn"; };
      case "sd" -> region.equals("IN") ? "Deva" : "Arab";
      case "tg" -> region.equals("PK") ? "Arab" : "Cyrl";
      case "ug" -> switch (region) { case "KZ", "MN" -> "Cyrl"; default -> "Arab"; };
      case "pi" -> switch (region) { case "IN" -> "Deva"; case "LK" -> "Sinh"; case "MM" -> "Mymr"; case "TH" -> "Thai"; default -> "Latn"; };
      // The pseudolocales, so that only who asks for them gets their texts.
      case "en" -> region.equals("XA") ? "~~~A" : "";
      case "ar" -> region.equals("XB") ? "~~~B" : "";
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

  // CLDR's parent locales, as in AOSP's LocaleDataLookup.cpp: the regions whose English comes from en-001 or en-150.
  private static final String WORLD_ENGLISH = " AG AI AU BB BM BS BW BZ CC CK CM CX CY DG DM ER FJ FK FM GB GD GG GH GI GM GS GY HK ID IE IL IM IN IO JE JM KE KI KN "
      + "KY LC LR LS MG MO MS MT MU MV MW MY NA NF NG NR NU NZ PG PK PN PW RW SB SC SD SG SH SL SS SX SZ TC TK TO TT TV TZ UG "
      + "VC VG VU WS ZA ZM ZW ";
  private static final String EUROPEAN_ENGLISH = " AT BE CH CZ DE DK EE ES FI FR GE HU IT LT LV NL NO PL PT RO SE SI SK UA ";
  /** AOSP's representative locales of the two-letter languages: where a language is mainly from. */
  private static final String REPRESENTATIVE = " aaET abGE aeIR afZA akGH amET anES arEG asIN avRU ayBO azAZ azIR baRU beBY bgBG biVU bmML bnBD boCN brFR bsBA caES "
      + "ceRU chGU coFR crCA csCZ cuBG cuRU cvRU cyGB daDK deDE dvMV dzBT eeGH elGR enGB enUS esES esMX esUS etEE euES faIR "
      + "ffGN ffSN fiFI fjFJ foFO frFR fyNL gaIE gdGB glES gnPY guIN gvIM haNG heIL hiIN hoPG hrHR htHT huHU hyAM hzNA idID "
      + "ieEE igNG iiCN ikUS inID isIS itIT iuCA iwIL jaJP jiUA jvID jwID kaGE kgCD kiKE kjNA kkCN kkKZ klGL kmKH knIN koKR "
      + "krNG ksIN kuAM kuGE kuIQ kuTR kvRU kwGB kyCN kyKG kyTR laVA lbLU lgUG liNL lnCD loLA ltLT luCD lvLV mgMG mhMH miNZ "
      + "mkMK mlIN mnCN mnMN moRO mrIN msMY mtMT myMM naNR nbNO ndZW neNP ngNA nlNL nnNO noNO nrZA nvUS nyMW ocFR ojCA omET "
      + "orIN osGE paIN paPK piGB piIN piLK piMM piTH plPL psAF ptBR quPE rmCH rnBI roRO ruRU rwRW saIN scIT sdIN sdPK seNO "
      + "sgCF siLK skSK slSI smWS snZW soSO sqAL srRS ssZA stZA suID svSE swTZ taIN teIN tgPK tgTJ thTH tiET tkTM tlPH tnZA "
      + "toTO trTR tsZA ttRU tyPF ugCN ugKZ ukUA urPK uzAF uzUZ veZA viVN waBE woSN xhZA yiUA yoNG zaCN zhCN zhTW zuZA ";

  /** A region and those it takes its texts from, down to the language alone, which is "". */
  private static List<String> ancestors(String language, String region) {
    List<String> all = new ArrayList<>();
    for (String r = region; !r.isEmpty(); r = parent(language, r)) all.add(r);
    all.add("");
    return all;
  }

  private static String parent(String language, String region) {
    String word = " " + region + " ";
    return switch (language) {
      case "en" -> region.equals("150") || WORLD_ENGLISH.contains(word) ? "001" : EUROPEAN_ENGLISH.contains(word) ? "150" : "";
      case "es" -> " AR BO BR BZ CL CO CR CU DO EC GT HN MX NI PA PE PR PY SV US UY VE ".contains(word) ? "419" : "";
      case "pt" -> " AO CH CV GQ GW LU MO MZ ST TL ".contains(word) ? "PT" : "";
      case "ar" -> " AE DZ EH LY MA TN ".contains(word) ? "015" : "";
      case "zh" -> region.equals("MO") ? "HK" : "";
      default -> "";
    };
  }

  /** Above 0 when region a's texts suit the wanted region better than b's: AOSP's localeDataCompareRegions. */
  private static int compareRegions(String language, String a, String b, String wanted) {
    if (a.equals(b)) return 0;
    if (language.equals("es")) { // es-US and es-MX stand for es-419 where that is missing
      boolean one = a.equals("US") || a.equals("MX"), two = b.equals("US") || b.equals("MX");
      if (one && !two && !b.equals("419")) a = "419";
      else if (two && !one && !a.equals("419")) b = "419";
    }
    List<String> up = ancestors(language, wanted);
    for (String r : up) if (r.equals(a) || r.equals(b)) return r.equals(a) ? 1 : -1;
    int far = distance(language, b, up) - distance(language, a, up);
    if (far != 0) return far;
    boolean main = REPRESENTATIVE.contains(" " + language + a + " ");
    if (main != REPRESENTATIVE.contains(" " + language + b + " ")) return main ? 1 : -1;
    return a.length() != b.length() ? b.length() - a.length() : b.compareTo(a);
  }

  private static int distance(String language, String region, List<String> up) {
    int steps = 0;
    for (; !up.contains(region); region = parent(language, region)) steps++; // "" is in both
    return steps + up.indexOf(region);
  }

  private static boolean likeUs(String region) { return !ancestors("en", region).contains("001"); }

  /** AOSP's isLocaleBetterThan. False says nothing: the other one's may be better or as good. */
  private boolean betterLocale(ResConfig o, ResConfig device) {
    if (!language.isEmpty() && !o.language.isEmpty()) return compareRegions(device.language, region, o.region, device.region) > 0;
    if (language.isEmpty() && o.language.isEmpty()) return false;
    boolean named = !language.isEmpty();
    // To a reader of US English, text with no language is nearer than en-GB.
    if (!device.language.equals("en") || !likeUs(device.region)) return named;
    String other = named ? region : o.region;
    return named == (device.region.equals("US") ? other.isEmpty() || other.equals("US") : likeUs(other));
  }

  /**
   * Whether this one, which matches, replaces another that does: AOSP's ResTable_config::isBetterThan, Android 17. It is
   * no order: a locale that is less near still goes on to the later qualifiers, so each is asked about the best so far.
   */
  boolean better(ResConfig o, ResConfig device) {
    if (mcc != o.mcc) return mcc != 0;
    if (mnc != o.mnc) return mnc != 0;
    if (betterLocale(o, device)) return true;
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
      // The higher one is scaled down, unless the lower one is enough (since Android 13 however near a lower one is).
      int wanted = device.density == 0 || device.density == ANY ? 160 : device.density;
      return Math.min(own, other) >= wanted && Math.max(own, other) > wanted ? own < other : own >= other;
    }
    if (touchscreen != o.touchscreen) return touchscreen != 0;
    if (((input ^ o.input) & 3) != 0) {
      if ((input & 3) == 0) return false;
      return (o.input & 3) == 0 || (input & 3) == (device.input & 3);
    }
    if (((input ^ o.input) & 12) != 0) return (input & 12) != 0;
    if (keyboard != o.keyboard) return keyboard != 0;
    if (navigation != o.navigation) return navigation != 0;
    if (screenWidth + screenHeight != o.screenWidth + o.screenHeight) return screenWidth + screenHeight > o.screenWidth + o.screenHeight;
    return sdk > o.sdk;
  }
}
