package android.telephony;

import java.util.ArrayList;

/** How a text is cut into short messages: 7 bits a letter from the GSM alphabet, or 16 for everything. */
final class Gsm {
  private static final String BASIC = "@\u00a3$\u00a5\u00e8\u00e9\u00f9\u00ec\u00f2\u00c7\n\u00d8\u00f8\r\u00c5\u00e5\u0394_\u03a6\u0393\u039b\u03a9\u03a0\u03a8\u03a3\u0398\u039e\u00c6\u00e6\u00df\u00c9"
      + " !\"#\u00a4%&'()*+,-./0123456789:;<=>?\u00a1ABCDEFGHIJKLMNOPQRSTUVWXYZ\u00c4\u00d6\u00d1\u00dc\u00a7\u00bfabcdefghijklmnopqrstuvwxyz\u00e4\u00f6\u00f1\u00fc\u00e0";
  private static final String EXTENDED = "\f^{}\\[~]|\u20ac"; // an escape and a letter
  private Gsm() {}

  /** Seven-bit units of a letter, or 0 outside the alphabet. */
  private static int units(char c, boolean loose) { return BASIC.indexOf(c) >= 0 ? 1 : EXTENDED.indexOf(c) >= 0 ? 2 : loose ? 1 : 0; }

  /** Messages, units used, units left in the last one, encoding (1 is 7 bits, 3 is 16), and no national tables. */
  static int[] length(CharSequence text, boolean only7bit) {
    int units = 0;
    for (int i = 0; i < text.length() && units >= 0; i++) {
      int n = units(text.charAt(i), only7bit);
      units = n == 0 ? -1 : units + n;
    }
    if (units >= 0) {
      if (units <= 160) return new int[]{1, units, 160 - units, 1, 0, 0};
      int parts = divide(text, only7bit).size(), last = 0;
      ArrayList<String> all = divide(text, only7bit);
      String end = all.get(parts - 1);
      for (int i = 0; i < end.length(); i++) last += units(end.charAt(i), only7bit);
      return new int[]{parts, units, 153 - last, 1, 0, 0};
    }
    int n = text.length();
    if (n <= 70) return new int[]{1, n, 70 - n, 3, 0, 0};
    ArrayList<String> all = divide(text, only7bit);
    return new int[]{all.size(), n, 67 - all.get(all.size() - 1).length(), 3, 0, 0};
  }

  static ArrayList<String> divide(CharSequence text, boolean only7bit) {
    boolean wide = false;
    int total = 0;
    for (int i = 0; i < text.length(); i++) {
      int n = units(text.charAt(i), only7bit);
      wide |= n == 0;
      total += n;
    }
    ArrayList<String> out = new ArrayList<>();
    if (wide ? text.length() <= 70 : total <= 160) {
      if (text.length() > 0) out.add(text.toString());
      return out;
    }
    int limit = wide ? 67 : 153, from = 0, used = 0;
    for (int i = 0; i < text.length(); i++) {
      int n = wide ? 1 : units(text.charAt(i), only7bit);
      if (used + n > limit || wide && used + 2 > limit && Character.isHighSurrogate(text.charAt(i))) {
        out.add(text.subSequence(from, i).toString());
        from = i;
        used = 0;
      }
      used += n;
    }
    out.add(text.subSequence(from, text.length()).toString());
    return out;
  }
}
