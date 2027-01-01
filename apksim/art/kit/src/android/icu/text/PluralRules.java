package android.icu.text;

import android.icu.util.ULocale;
import java.math.BigDecimal;
import java.util.Arrays;
import java.util.Locale;
import java.util.Set;
import java.util.TreeSet;

/** CLDR's plural rules: which form of a word goes with a number. */
public class PluralRules implements java.io.Serializable {
  public static final String KEYWORD_ZERO = "zero", KEYWORD_ONE = "one", KEYWORD_TWO = "two", KEYWORD_FEW = "few", KEYWORD_MANY = "many", KEYWORD_OTHER = "other";
  public static final double NO_UNIQUE_VALUE = -0.00123456789;
  public static final PluralRules DEFAULT = new PluralRules("root", false);
  public enum PluralType { CARDINAL, ORDINAL }

  private final String language;
  private final boolean ordinal;
  private PluralRules(String language, boolean ordinal) { this.language = language; this.ordinal = ordinal; }

  public static PluralRules forLocale(Locale locale) { return forLocale(locale, PluralType.CARDINAL); }
  public static PluralRules forLocale(ULocale locale) { return forLocale(locale.toLocale(), PluralType.CARDINAL); }
  public static PluralRules forLocale(ULocale locale, PluralType type) { return forLocale(locale.toLocale(), type); }
  public static PluralRules forLocale(Locale locale, PluralType type) {
    String language = new Locale(locale.getLanguage()).getLanguage();
    if (type == PluralType.ORDINAL && !" en de es ru pl nl da nb no fi cs pt ja zh ko fr tr ar id ".contains(" " + language + " "))
      throw new UnsupportedOperationException("android.icu.text.PluralRules ordinals of " + language);
    return new PluralRules(language.equals("pt") && locale.getCountry().equals("PT") ? "pt-PT" : language, type == PluralType.ORDINAL);
  }

  public String select(double number) { return select(BigDecimal.valueOf(Math.abs(number)).stripTrailingZeros()); }
  public String select(android.icu.number.FormattedNumber number) { return select(number.toBigDecimal().abs()); }

  /** The number as shown: 1.0 has a fraction and 1 does not. */
  String select(BigDecimal number) {
    int v = Math.max(0, number.scale());
    long i = number.longValue(), f = v == 0 ? 0 : number.remainder(BigDecimal.ONE).movePointRight(v).longValue();
    boolean whole = f == 0;
    long ten = i % 10, hundred = i % 100;
    if (ordinal) return ordinal(i, ten, hundred, whole);
    switch (language) {
      case "ja": case "zh": case "ko": case "vi": case "th": case "id": case "ms": case "lo": case "my": case "km": case "bo": case "dz": case "ig": case "yo": case "wo": case "root": return KEYWORD_OTHER;
      case "fr": return i <= 1 ? KEYWORD_ONE : million(i, v);
      case "pt": return i <= 1 ? KEYWORD_ONE : million(i, v);
      case "hy": case "ff": case "kab": return i <= 1 ? KEYWORD_ONE : KEYWORD_OTHER;
      case "es": return i == 1 && whole ? KEYWORD_ONE : million(i, v);
      case "it": case "ca": case "pt-PT": return i == 1 && v == 0 ? KEYWORD_ONE : million(i, v);
      case "hi": case "bn": case "gu": case "kn": case "zu": case "am": case "fa": case "as": return i == 0 || i == 1 && whole ? KEYWORD_ONE : KEYWORD_OTHER;
      case "pa": case "ak": case "ln": case "mg": return i <= 1 && whole ? KEYWORD_ONE : KEYWORD_OTHER;
      case "ru": case "uk": case "be":
        if (v != 0) return KEYWORD_OTHER;
        return ten == 1 && hundred != 11 ? KEYWORD_ONE : ten >= 2 && ten <= 4 && (hundred < 12 || hundred > 14) ? KEYWORD_FEW : KEYWORD_MANY;
      case "sr": case "hr": case "bs": {
        long t = v == 0 ? ten : f % 10, h = v == 0 ? hundred : f % 100;
        return t == 1 && h != 11 ? KEYWORD_ONE : t >= 2 && t <= 4 && (h < 12 || h > 14) ? KEYWORD_FEW : KEYWORD_OTHER;
      }
      case "pl":
        if (v != 0) return KEYWORD_OTHER;
        return i == 1 ? KEYWORD_ONE : ten >= 2 && ten <= 4 && (hundred < 12 || hundred > 14) ? KEYWORD_FEW : KEYWORD_MANY;
      case "cs": case "sk": return v != 0 ? KEYWORD_MANY : i == 1 ? KEYWORD_ONE : i >= 2 && i <= 4 ? KEYWORD_FEW : KEYWORD_OTHER;
      case "sl": return v != 0 ? KEYWORD_FEW : hundred == 1 ? KEYWORD_ONE : hundred == 2 ? KEYWORD_TWO : hundred == 3 || hundred == 4 ? KEYWORD_FEW : KEYWORD_OTHER;
      case "lt":
        if (!whole) return KEYWORD_MANY;
        return hundred >= 11 && hundred <= 19 ? KEYWORD_OTHER : ten == 1 ? KEYWORD_ONE : ten >= 2 ? KEYWORD_FEW : KEYWORD_OTHER;
      case "lv":
        if (whole ? ten == 0 || hundred >= 11 && hundred <= 19 : v == 2 && f % 100 >= 11 && f % 100 <= 19) return KEYWORD_ZERO;
        return whole ? ten == 1 ? KEYWORD_ONE : KEYWORD_OTHER : f % 10 == 1 && (v != 2 || f % 100 != 11) ? KEYWORD_ONE : KEYWORD_OTHER;
      case "ro": return i == 1 && v == 0 ? KEYWORD_ONE : v != 0 || i == 0 || hundred >= 1 && hundred <= 19 ? KEYWORD_FEW : KEYWORD_OTHER;
      case "ar":
        if (!whole) return KEYWORD_OTHER;
        return i == 0 ? KEYWORD_ZERO : i == 1 ? KEYWORD_ONE : i == 2 ? KEYWORD_TWO : hundred >= 3 && hundred <= 10 ? KEYWORD_FEW : hundred >= 11 ? KEYWORD_MANY : KEYWORD_OTHER;
      case "he": return i == 1 && v == 0 || i == 0 && v != 0 ? KEYWORD_ONE : i == 2 && v == 0 ? KEYWORD_TWO : KEYWORD_OTHER;
      case "ga":
        if (!whole) return KEYWORD_OTHER;
        return i == 1 ? KEYWORD_ONE : i == 2 ? KEYWORD_TWO : i >= 3 && i <= 6 ? KEYWORD_FEW : i >= 7 && i <= 10 ? KEYWORD_MANY : KEYWORD_OTHER;
      case "cy":
        if (!whole) return KEYWORD_OTHER;
        return i == 0 ? KEYWORD_ZERO : i == 1 ? KEYWORD_ONE : i == 2 ? KEYWORD_TWO : i == 3 ? KEYWORD_FEW : i == 6 ? KEYWORD_MANY : KEYWORD_OTHER;
      case "is": return whole && ten == 1 && hundred != 11 || !whole && f % 10 == 1 && f % 100 != 11 ? KEYWORD_ONE : KEYWORD_OTHER;
      case "mk": return v == 0 && ten == 1 && hundred != 11 || f % 10 == 1 && f % 100 != 11 ? KEYWORD_ONE : KEYWORD_OTHER;
      case "da": return i == 1 && whole || !whole && i <= 1 ? KEYWORD_ONE : KEYWORD_OTHER;
      // One whatever its fraction: 1.0 as well as 1.
      case "tr": case "hu": case "bg": case "el": case "nb": case "nn": case "no": case "ka": case "kk": case "az": case "eu": case "sq": case "ta": case "te": case "ml": case "mr": case "ne": case "mn": case "uz": case "ky":
        return i == 1 && whole ? KEYWORD_ONE : KEYWORD_OTHER;
      default: return i == 1 && v == 0 ? KEYWORD_ONE : KEYWORD_OTHER; // en, de, nl, sv, fi, et, sw, ur, gl...
    }
  }
  private static String million(long i, int v) { return i != 0 && i % 1000000 == 0 && v == 0 ? KEYWORD_MANY : KEYWORD_OTHER; }

  private String ordinal(long i, long ten, long hundred, boolean whole) {
    if (language.equals("en") && whole) return ten == 1 && hundred != 11 ? KEYWORD_ONE : ten == 2 && hundred != 12 ? KEYWORD_TWO : ten == 3 && hundred != 13 ? KEYWORD_FEW : KEYWORD_OTHER;
    return language.equals("fr") && i == 1 && whole ? KEYWORD_ONE : KEYWORD_OTHER;
  }

  public Set<String> getKeywords() {
    Set<String> out = new TreeSet<>(Arrays.asList(KEYWORD_OTHER));
    for (int n = 0; n <= 200; n++) out.add(select(n));
    for (String s : new String[]{"0.1", "1.0", "1.5", "2.5", "1000000"}) out.add(select(new BigDecimal(s)));
    return out;
  }
  @Override public boolean equals(Object o) { return o instanceof PluralRules && equals((PluralRules) o); }
  public boolean equals(PluralRules o) { return o != null && language.equals(o.language) && ordinal == o.ordinal; }
  @Override public int hashCode() { return language.hashCode() * 2 + (ordinal ? 1 : 0); }
}
