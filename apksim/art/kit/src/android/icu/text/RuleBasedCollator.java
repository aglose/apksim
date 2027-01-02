package android.icu.text;

import java.util.Locale;

/** A locale's order, over the library's. */
public final class RuleBasedCollator extends Collator {
  private java.text.Collator plain;
  private int strength = TERTIARY, decomposition = NO_DECOMPOSITION;
  private boolean numeric, upperFirst, lowerFirst, caseLevel, shifted;
  RuleBasedCollator(Locale locale) { plain = java.text.Collator.getInstance(locale); plain.setStrength(java.text.Collator.TERTIARY); numeric = "true".equals(locale.getUnicodeLocaleType("kn")) || "".equals(locale.getUnicodeLocaleType("kn")); }
  public RuleBasedCollator(String rules) throws Exception { plain = new java.text.RuleBasedCollator(rules); }

  private int text(String a, String b) {
    int order = plain.compare(a, b);
    if (order == 0 && caseLevel && strength < TERTIARY) order = -Integer.compare(cases(a), cases(b));
    if (order != 0 && (upperFirst || lowerFirst) && a.equalsIgnoreCase(b)) order = (a.compareTo(b) < 0) == upperFirst ? -1 : 1;
    if (order == 0 && strength == IDENTICAL) order = a.compareTo(b);
    return Integer.signum(order);
  }
  private static int cases(String s) { int n = 0; for (int i = 0; i < s.length(); i++) if (Character.isUpperCase(s.charAt(i))) n++; return n; }
  private static int digits(String s, int at) { while (at < s.length() && Character.isDigit(s.charAt(at))) at++; return at; }
  private static int other(String s, int at) { while (at < s.length() && !Character.isDigit(s.charAt(at))) at++; return at; }

  @Override public int compare(String a, String b) {
    if (shifted) { a = a.replaceAll("[\\p{Punct}\\s]", ""); b = b.replaceAll("[\\p{Punct}\\s]", ""); }
    if (!numeric) return text(a, b);
    int i = 0, j = 0;
    while (i < a.length() && j < b.length()) {
      int order, m, n;
      if (Character.isDigit(a.charAt(i)) && Character.isDigit(b.charAt(j))) {
        m = digits(a, i);
        n = digits(b, j);
        order = new java.math.BigInteger(a.substring(i, m)).compareTo(new java.math.BigInteger(b.substring(j, n)));
      } else {
        m = Math.max(other(a, i), Character.isDigit(a.charAt(i)) ? digits(a, i) : 0);
        n = Math.max(other(b, j), Character.isDigit(b.charAt(j)) ? digits(b, j) : 0);
        order = text(a.substring(i, m), b.substring(j, n));
      }
      if (order != 0) return order;
      i = m;
      j = n;
    }
    return Integer.compare(a.length() - i, b.length() - j);
  }
  @Override public int getStrength() { return strength; }
  @Override public void setStrength(int s) {
    if (s != PRIMARY && s != SECONDARY && s != TERTIARY && s != QUATERNARY && s != IDENTICAL) throw new IllegalArgumentException("Incorrect comparison level.");
    strength = s;
    plain.setStrength(s == PRIMARY ? java.text.Collator.PRIMARY : s == SECONDARY ? java.text.Collator.SECONDARY : java.text.Collator.TERTIARY);
  }
  @Override public int getDecomposition() { return decomposition; }
  @Override public void setDecomposition(int mode) {
    if (mode != NO_DECOMPOSITION && mode != CANONICAL_DECOMPOSITION) throw new IllegalArgumentException("Wrong decomposition mode.");
    decomposition = mode;
    plain.setDecomposition(mode == NO_DECOMPOSITION ? java.text.Collator.NO_DECOMPOSITION : java.text.Collator.CANONICAL_DECOMPOSITION);
  }
  public boolean getNumericCollation() { return numeric; }
  public void setNumericCollation(boolean on) { numeric = on; }
  public boolean isUpperCaseFirst() { return upperFirst; }
  public void setUpperCaseFirst(boolean on) { upperFirst = on; if (on) lowerFirst = false; }
  public boolean isLowerCaseFirst() { return lowerFirst; }
  public void setLowerCaseFirst(boolean on) { lowerFirst = on; if (on) upperFirst = false; }
  public void setCaseFirstDefault() { upperFirst = lowerFirst = false; }
  public boolean isCaseLevel() { return caseLevel; }
  public void setCaseLevel(boolean on) { caseLevel = on; }
  public boolean isAlternateHandlingShifted() { return shifted; }
  public void setAlternateHandlingShifted(boolean on) { shifted = on; }
  @Override public Object clone() throws CloneNotSupportedException { RuleBasedCollator c = (RuleBasedCollator) super.clone(); c.plain = (java.text.Collator) plain.clone(); return c; }
}
