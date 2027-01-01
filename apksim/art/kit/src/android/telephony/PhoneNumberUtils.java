package android.telephony;

import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.text.Editable;
import android.text.Spannable;
import android.text.style.TtsSpan;
import java.util.Locale;

/** Phone numbers as strings. Numbers are written the national way for the North American plan. Others would need the tables
 * of every country, and are refused by name. */
public class PhoneNumberUtils {
  public static final int BCD_EXTENDED_TYPE_CALLED_PARTY = 2, BCD_EXTENDED_TYPE_EF_ADN = 1, FORMAT_JAPAN = 2,
      FORMAT_NANP = 1, FORMAT_UNKNOWN = 0, TOA_International = 145, TOA_Unknown = 129;
  public static final char PAUSE = ',', WAIT = ';', WILD = 'N';
  public PhoneNumberUtils() {}

  // -- Letters

  public static boolean isISODigit(char c) { return c >= '0' && c <= '9'; }
  public static final boolean is12Key(char c) { return isISODigit(c) || c == '*' || c == '#'; }
  public static final boolean isDialable(char c) { return is12Key(c) || c == '+' || c == WILD; }
  public static final boolean isReallyDialable(char c) { return is12Key(c) || c == '+'; }
  public static final boolean isNonSeparator(char c) { return isDialable(c) || c == WAIT || c == PAUSE; }
  public static final boolean isStartsPostDial(char c) { return c == PAUSE || c == WAIT; }

  public static String stripSeparators(String number) {
    if (number == null) return null;
    StringBuilder out = new StringBuilder();
    for (char c : number.toCharArray()) {
      int digit = Character.digit(c, 10);
      if (digit >= 0) out.append(digit);
      else if (isNonSeparator(c)) out.append(c);
    }
    return out.toString();
  }
  public static String normalizeNumber(String number) {
    if (number == null || number.isEmpty()) return "";
    StringBuilder out = new StringBuilder();
    for (char c : number.toCharArray()) {
      int digit = Character.digit(c, 10);
      if (digit >= 0) out.append(digit);
      else if (out.length() == 0 && c == '+') out.append(c);
      else if (c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z') return normalizeNumber(convertKeypadLettersToDigits(number));
    }
    return out.toString();
  }
  public static String replaceUnicodeDigits(String number) {
    StringBuilder out = new StringBuilder();
    for (char c : number.toCharArray()) {
      int digit = Character.digit(c, 10);
      if (digit >= 0) out.append(digit); else out.append(c);
    }
    return out.toString();
  }
  public static String convertKeypadLettersToDigits(String text) {
    if (text == null) return null;
    char[] out = text.toCharArray();
    for (int i = 0; i < out.length; i++) {
      char c = Character.toLowerCase(out[i]);
      if (c >= 'a' && c <= 'z') out[i] = "22233344455566677778889999".charAt(c - 'a');
    }
    return new String(out);
  }
  public static String extractNetworkPortion(String number) {
    if (number == null) return null;
    StringBuilder out = new StringBuilder();
    for (char c : number.toCharArray()) {
      int digit = Character.digit(c, 10);
      if (digit >= 0) out.append(digit);
      else if (c == '+') { if (out.length() == 0 || out.toString().equals("*31#") || out.toString().equals("#31#")) out.append(c); }
      else if (isDialable(c)) out.append(c);
      else if (isStartsPostDial(c)) break;
    }
    return out.toString();
  }
  public static String extractPostDialPortion(String number) {
    if (number == null) return null;
    int at = -1;
    for (int i = 0; i < number.length() && at < 0; i++) if (isStartsPostDial(number.charAt(i))) at = i;
    StringBuilder out = new StringBuilder();
    for (int i = at; at >= 0 && i < number.length(); i++) if (isNonSeparator(number.charAt(i))) out.append(number.charAt(i));
    return out.toString();
  }
  public static boolean isGlobalPhoneNumber(String number) { return number != null && number.matches("[\\+]?[0-9.-]+"); }
  public static boolean isWellFormedSmsAddress(String address) {
    String net = extractNetworkPortion(address);
    if (net == null || net.isEmpty() || net.equals("+")) return false;
    for (char c : net.toCharArray()) if (!isDialable(c)) return false;
    return true;
  }
  public static String getStrippedReversed(String number) {
    String net = network(number);
    return net == null ? null : new StringBuilder(net).reverse().toString();
  }
  private static String network(String number) { return number == null ? null : extractNetworkPortion(number); }
  public static String toCallerIDMinMatch(String number) {
    String net = network(number);
    if (net == null) return null;
    StringBuilder out = new StringBuilder(net).reverse();
    if (out.length() > 7) out.setLength(7);
    return out.toString();
  }

  // -- Two numbers

  public static boolean compare(Context context, String a, String b) { return compare(a, b); }
  /** Whether two numbers are close enough for a caller's name: the same last seven digits, and what is before them a trunk or country prefix. */
  public static boolean compare(String a, String b) {
    if (a == null || b == null) return a == b;
    if (a.isEmpty() || b.isEmpty()) return false;
    String x = network(a).replace("N", ""), y = network(b).replace("N", "");
    int i = x.length() - 1, j = y.length() - 1, same = 0;
    while (i >= 0 && j >= 0 && x.charAt(i) == y.charAt(j)) { i--; j--; same++; }
    if (same < MIN_MATCH) return x.length() == y.length() && x.length() == same;
    if (i < 0 || j < 0) return true;
    String p = x.substring(0, i + 1), q = y.substring(0, j + 1);
    return international(p) && international(q) || trunk(p) && country(q) || trunk(q) && country(p);
  }
  private static final int MIN_MATCH = 7;
  private static boolean international(String p) { return p.matches("[^0-9]*(\\+|00|011)[^0-9]*"); }
  private static boolean trunk(String p) { return p.matches("[^0-9]*0[^0-9]*"); }
  private static boolean country(String p) { return p.matches("[^0-9]*(\\+|00|011)[0-9]{1,3}[^0-9]*"); }
  public static boolean areSamePhoneNumber(String a, String b, String country) {
    String x = formatNumberToE164(a, country), y = formatNumberToE164(b, country);
    return x != null && x.equals(y);
  }

  // -- Writing

  private static void planned(String country) {
    if (country == null || getFormatTypeForLocale(new Locale("", country)) != FORMAT_NANP) throw new UnsupportedOperationException("PhoneNumberUtils number plan of " + country);
  }
  /** Ten digits of the North American plan, from what may have a 1 or +1 in front, or null. */
  private static String nanp(String number) {
    String d = normalizeNumber(number);
    if (d.startsWith("+1")) d = d.substring(2);
    else if (d.startsWith("+")) return null;
    else if (d.length() == 11 && d.startsWith("1")) d = d.substring(1);
    return d.matches("[2-9][0-9]{2}[2-9][0-9]{6}") ? d : null;
  }
  private static boolean foreign(String number) { String d = normalizeNumber(number); return d.startsWith("+") && !d.startsWith("+1"); }
  public static String formatNumber(String number, String country) {
    if (number == null || number.startsWith("#") || number.startsWith("*")) return number;
    planned(country);
    if (foreign(number)) return abroad(number);
    String d = nanp(number);
    if (d == null) return null;
    String local = d.substring(0, 3) + "-" + d.substring(3, 6) + "-" + d.substring(6);
    String typed = normalizeNumber(number);
    return typed.startsWith("+") ? "+1 " + local : typed.length() == 11 ? "1 " + local : "(" + d.substring(0, 3) + ") " + local.substring(4);
  }
  private static String abroad(String number) {
    String digits = normalizeNumber(number);
    throw new UnsupportedOperationException("PhoneNumberUtils number plan of " + digits.substring(0, Math.min(3, digits.length())) + "...");
  }
  public static String formatNumber(String number, String e164, String country) {
    if (number == null) return null;
    for (char c : number.toCharArray()) if (!isDialable(c)) return number;
    String out = formatNumber(e164 != null && e164.startsWith("+") && !foreign(e164) ? e164.substring(2) : number, country);
    return out == null ? number : out;
  }
  public static String formatNumberToE164(String number, String country) {
    planned(country);
    if (foreign(number)) return abroad(number);
    String d = nanp(number);
    return d == null ? null : "+1" + d;
  }
  public static String formatNumberToRFC3966(String number, String country) {
    planned(country);
    if (foreign(number)) return abroad(number);
    String d = nanp(number);
    return d == null ? null : "tel:+1-" + d.substring(0, 3) + "-" + d.substring(3, 6) + "-" + d.substring(6);
  }

  // -- The old formatting of a number as it is typed

  public static int getFormatTypeForLocale(Locale locale) {
    switch (locale.getCountry()) {
      case "US": case "CA": case "AG": case "AI": case "AS": case "BB": case "BM": case "BS": case "DM": case "DO": case "GD": case "GU": case "JM":
      case "KN": case "KY": case "LC": case "MP": case "MS": case "PR": case "TC": case "TT": case "VC": case "VG": case "VI": return FORMAT_NANP;
      case "JP": return FORMAT_JAPAN;
      default: return FORMAT_UNKNOWN;
    }
  }
  public static String formatNumber(String number) {
    Editable e = Editable.Factory.getInstance().newEditable(number);
    formatNumber(e, getFormatTypeForLocale(Locale.getDefault()));
    return e.toString();
  }
  public static void formatNumber(Editable text, int type) {
    if (text.length() > 2 && text.charAt(0) == '+') type = text.charAt(1) == '1' ? FORMAT_NANP : text.toString().startsWith("+81") ? FORMAT_JAPAN : FORMAT_UNKNOWN;
    if (type == FORMAT_NANP) formatNanpNumber(text);
    else if (type == FORMAT_JAPAN) formatJapaneseNumber(text);
    else dashless(text);
  }
  private static void dashless(Editable text) { for (int i = 0; i < text.length(); ) if (text.charAt(i) == '-') text.delete(i, i + 1); else i++; }
  public static void formatNanpNumber(Editable text) {
    int length = text.length();
    if (length > "+1-nnn-nnn-nnnn".length() || length <= 5) return;
    String before = text.toString();
    dashless(text);
    length = text.length();
    int[] dashes = new int[3];
    int n = 0, digits = 0;
    final int START = 1, ONE = 2, PLUS = 3, DASH = 4;
    int state = START;
    for (int i = 0; i < length; i++) {
      char c = text.charAt(i);
      if (c == '1' && (digits == 0 || state == PLUS)) { state = ONE; continue; }
      if (c == '+' && i == 0) { state = PLUS; continue; }
      if (!isISODigit(c) || state == PLUS) { text.replace(0, text.length(), before); return; }
      if (state == ONE) dashes[n++] = i;
      else if (state != DASH && (digits == 3 || digits == 6)) dashes[n++] = i;
      digits++;
      state = 0;
    }
    if (digits == 7) n--; // a local number: the group is three and four
    for (int i = 0; i < n; i++) text.replace(dashes[i] + i, dashes[i] + i, "-");
    for (int end = text.length(); end > 0 && text.charAt(end - 1) == '-'; end--) text.delete(end - 1, end);
  }
  public static void formatJapaneseNumber(Editable text) { throw new UnsupportedOperationException("PhoneNumberUtils.formatJapaneseNumber"); }

  // -- What a phone knows

  public static boolean isEmergencyNumber(String number) {
    String net = number == null ? null : extractNetworkPortion(number);
    return "112".equals(net) || "911".equals(net); // those of a device without a SIM
  }
  public static boolean isLocalEmergencyNumber(Context context, String number) { return isEmergencyNumber(number); }
  public static boolean isVoiceMailNumber(String number) { return false; } // no SIM names one
  public static boolean isWpsCallNumber(String number) { return number != null && number.matches("(\\*272|\\*31#\\*272|#31#\\*272).*"); }
  public static String getNumberFromIntent(Intent intent, Context context) {
    Uri uri = intent.getData();
    if (uri == null || uri.getScheme() == null) return null;
    if (uri.getScheme().equals("tel") || uri.getScheme().equals("sip")) return uri.getSchemeSpecificPart();
    if (context == null) return null;
    try (android.database.Cursor c = context.getContentResolver().query(uri, new String[]{"data1"}, null, null, null)) { return c != null && c.moveToFirst() ? c.getString(0) : null; }
  }

  // -- As a SIM stores them, and as they are spoken

  public static int toaFromString(String s) { return s != null && s.startsWith("+") ? TOA_International : TOA_Unknown; }
  public static String stringFromStringAndTOA(String s, int toa) { return s == null ? null : toa == TOA_International && !s.isEmpty() && s.charAt(0) != '+' ? "+" + s : s; }
  public static byte[] networkPortionToCalledPartyBCD(String s) { return numberToCalledPartyBCD(extractNetworkPortion(s)); }
  public static byte[] numberToCalledPartyBCD(String number) { return numberToCalledPartyBCD(number, BCD_EXTENDED_TYPE_EF_ADN); }
  public static byte[] numberToCalledPartyBCD(String number, int type) {
    boolean plus = number.indexOf('+') >= 0;
    String digits = number.replace("+", "");
    if (digits.isEmpty()) return null;
    String letters = type == BCD_EXTENDED_TYPE_CALLED_PARTY ? "0123456789*#abc" : "0123456789*#,N;";
    byte[] out = new byte[(digits.length() + 1) / 2 + 1];
    out[0] = (byte) (plus ? TOA_International : TOA_Unknown);
    for (int i = 0; i < digits.length(); i++) {
      int v = letters.indexOf(digits.charAt(i));
      if (v < 0) throw new RuntimeException("invalid char for BCD " + digits.charAt(i));
      out[1 + i / 2] |= (byte) (v << (i % 2 * 4));
    }
    if (digits.length() % 2 == 1) out[out.length - 1] |= (byte) 0xf0;
    return out;
  }
  public static String calledPartyBCDToString(byte[] bytes, int offset, int length) { return calledPartyBCDToString(bytes, offset, length, BCD_EXTENDED_TYPE_EF_ADN); }
  public static String calledPartyBCDToString(byte[] bytes, int offset, int length, int type) {
    if (length < 2) return "";
    String digits = calledPartyBCDFragmentToString(bytes, offset + 1, length - 1, type);
    return (bytes[offset] & 0xf0) == (TOA_International & 0xf0) && !digits.isEmpty() ? "+" + digits : digits;
  }
  public static String calledPartyBCDFragmentToString(byte[] bytes, int offset, int length) { return calledPartyBCDFragmentToString(bytes, offset, length, BCD_EXTENDED_TYPE_EF_ADN); }
  public static String calledPartyBCDFragmentToString(byte[] bytes, int offset, int length, int type) {
    String letters = type == BCD_EXTENDED_TYPE_CALLED_PARTY ? "0123456789*#abc" : "0123456789*#,N;";
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < length * 2; i++) {
      int v = bytes[offset + i / 2] >> i % 2 * 4 & 15;
      if (v == 15) break;
      out.append(letters.charAt(v));
    }
    return out.toString();
  }
  public static TtsSpan createTtsSpan(String number) {
    if (number == null) return null;
    TtsSpan.TelephoneBuilder b = new TtsSpan.TelephoneBuilder();
    String d = normalizeNumber(number);
    if (d.startsWith("+")) throw new UnsupportedOperationException("PhoneNumberUtils number plan of " + d.substring(0, 2));
    return b.setNumberParts(d).build();
  }
  public static CharSequence createTtsSpannable(CharSequence number) {
    if (number == null) return null;
    Spannable s = Spannable.Factory.getInstance().newSpannable(number);
    addTtsSpan(s, 0, s.length());
    return s;
  }
  public static void addTtsSpan(Spannable s, int start, int end) { s.setSpan(createTtsSpan(s.subSequence(start, end).toString()), start, end, Spannable.SPAN_EXCLUSIVE_EXCLUSIVE); }
}
