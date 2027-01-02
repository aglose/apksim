package android.icu.lang;

import android.icu.util.ULocale;
import java.util.Locale;

/** Facts about characters. */
public final class UCharacter {
  public static final int MIN_VALUE = 0, MAX_VALUE = 0x10ffff, MIN_RADIX = 2, MAX_RADIX = 36, TITLECASE_NO_LOWERCASE = 0x100, REPLACEMENT_CHAR = 0xfffd;
  private UCharacter() {}
  public static String toLowerCase(String s) { return s.toLowerCase(Locale.getDefault()); }
  public static String toLowerCase(Locale l, String s) { return s.toLowerCase(l); }
  public static String toLowerCase(ULocale l, String s) { return s.toLowerCase(l.toLocale()); }
  public static String toUpperCase(String s) { return s.toUpperCase(Locale.getDefault()); }
  public static String toUpperCase(Locale l, String s) { return s.toUpperCase(l); }
  public static String toUpperCase(ULocale l, String s) { return s.toUpperCase(l.toLocale()); }
  public static int toLowerCase(int c) { return Character.toLowerCase(c); }
  public static int toUpperCase(int c) { return Character.toUpperCase(c); }
  public static int toTitleCase(int c) { return Character.toTitleCase(c); }
  public static String toString(int c) { return new String(Character.toChars(c)); }
  public static int codePointAt(CharSequence s, int at) { return Character.codePointAt(s, at); }
  public static int codePointBefore(CharSequence s, int at) { return Character.codePointBefore(s, at); }
  public static int charCount(int c) { return Character.charCount(c); }
  public static char[] toChars(int c) { return Character.toChars(c); }
  public static int getType(int c) {
    // The library's numbers are ICU's, moved by one after the private use characters.
    int t = Character.getType(c);
    return t >= Character.PRIVATE_USE ? t - 1 : t;
  }
  public static String getName(int c) { return Character.isDefined(c) ? Character.getName(c) : null; }
  public static String getExtendedName(int c) { String n = getName(c); return n != null ? n : "<unassigned-" + String.format("%04X", c) + ">"; }
  public static int digit(int c) { return Character.digit(c, 10); }
  public static int digit(int c, int radix) { return Character.digit(c, radix); }
  public static int getNumericValue(int c) { return Character.getNumericValue(c); }
  public static boolean isDigit(int c) { return Character.isDigit(c); }
  public static boolean isLetter(int c) { return Character.isLetter(c); }
  public static boolean isLetterOrDigit(int c) { return Character.isLetterOrDigit(c); }
  public static boolean isLowerCase(int c) { return Character.isLowerCase(c); }
  public static boolean isUpperCase(int c) { return Character.isUpperCase(c); }
  public static boolean isUAlphabetic(int c) { return Character.isAlphabetic(c); }
  public static boolean isWhitespace(int c) { return Character.isWhitespace(c); }
  public static boolean isUWhiteSpace(int c) { return Character.isSpaceChar(c) || c >= 9 && c <= 13 || c == 0x85; }
  public static boolean isDefined(int c) { return Character.isDefined(c); }
  public static boolean isMirrored(int c) { return Character.isMirrored(c); }
  public static boolean isSupplementary(int c) { return Character.isSupplementaryCodePoint(c); }
  /** Answered by the engine: properties beyond the library's own, such as those of emoji. */
  public static native boolean hasBinaryProperty(int c, int property);
}
