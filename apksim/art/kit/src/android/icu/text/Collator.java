package android.icu.text;

import android.icu.util.ULocale;
import java.util.Comparator;
import java.util.Locale;

/** The order of a language's words. */
public abstract class Collator implements Comparator<Object>, Cloneable {
  public static final int CANONICAL_DECOMPOSITION = 17;
  public static final int FULL_DECOMPOSITION = 15;
  public static final int IDENTICAL = 15;
  public static final int NO_DECOMPOSITION = 16;
  public static final int PRIMARY = 0;
  public static final int QUATERNARY = 3;
  public static final int SECONDARY = 1;
  public static final int TERTIARY = 2;

  protected Collator() {}
  public static final Collator getInstance() { return getInstance(Locale.getDefault()); }
  public static final Collator getInstance(Locale locale) { return new RuleBasedCollator(locale); }
  public static final Collator getInstance(ULocale locale) { return new RuleBasedCollator(locale.toLocale()); }
  public static Locale[] getAvailableLocales() { return java.text.Collator.getAvailableLocales(); }
  public static final String[] getKeywordValuesForLocale(String key, ULocale locale, boolean commonlyUsed) { return new String[]{"standard"}; }
  public abstract int compare(String a, String b);
  public abstract int getStrength();
  public abstract void setStrength(int strength);
  public abstract void setDecomposition(int mode);
  public abstract int getDecomposition();
  @Override public int compare(Object a, Object b) { return compare(a.toString(), b.toString()); }
  public boolean equals(String a, String b) { return compare(a, b) == 0; }
}
