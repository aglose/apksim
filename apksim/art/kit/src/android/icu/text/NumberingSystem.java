package android.icu.text;

import android.icu.util.ULocale;
import java.util.Locale;

/** The digits numbers are written with. */
public class NumberingSystem {
  private static final String[][] KNOWN = {{"latn", "0"}, {"arab", "\u0660"}, {"arabext", "\u06f0"}, {"beng", "\u09e6"}, {"deva", "\u0966"}, {"gujr", "\u0ae6"}, {"guru", "\u0a66"}, {"khmr", "\u17e0"},
      {"knda", "\u0ce6"}, {"laoo", "\u0ed0"}, {"mlym", "\u0d66"}, {"mymr", "\u1040"}, {"orya", "\u0b66"}, {"tamldec", "\u0be6"}, {"telu", "\u0c66"}, {"thai", "\u0e50"}, {"tibt", "\u0f20"}, {"fullwide", "\uff10"}};
  public static final NumberingSystem LATIN = new NumberingSystem("latn", '0');
  private final String name;
  private final char zero;
  private NumberingSystem(String name, char zero) { this.name = name; this.zero = zero; }
  public NumberingSystem() { this("latn", '0'); }
  public static NumberingSystem getInstance() { return getInstance(Locale.getDefault()); }
  public static NumberingSystem getInstance(ULocale locale) { return getInstance(locale.toLocale()); }
  public static NumberingSystem getInstance(Locale locale) {
    String asked = locale.getUnicodeLocaleType("nu");
    NumberingSystem own = asked == null ? null : getInstanceByName(asked);
    if (own != null) return own;
    char zero = java.text.DecimalFormatSymbols.getInstance(locale).getZeroDigit();
    for (String[] k : KNOWN) if (k[1].charAt(0) == zero) return new NumberingSystem(k[0], zero);
    return LATIN;
  }
  public static NumberingSystem getInstanceByName(String name) {
    for (String[] k : KNOWN) if (k[0].equals(name)) return new NumberingSystem(name, k[1].charAt(0));
    return null;
  }
  public static String[] getAvailableNames() {
    String[] all = new String[KNOWN.length];
    for (int i = 0; i < all.length; i++) all[i] = KNOWN[i][0];
    java.util.Arrays.sort(all);
    return all;
  }
  public String getName() { return name; }
  public int getRadix() { return 10; }
  public boolean isAlgorithmic() { return false; }
  public String getDescription() { StringBuilder s = new StringBuilder(); for (int i = 0; i < 10; i++) s.append((char) (zero + i)); return s.toString(); }
}
