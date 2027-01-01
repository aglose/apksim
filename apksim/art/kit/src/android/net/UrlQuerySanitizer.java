package android.net;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** The parameters of a query, each passed through a filter for characters that may do harm. */
public class UrlQuerySanitizer {
  /** Turns a value into a harmless one. */
  public interface ValueSanitizer { String sanitize(String value); }

  public class ParameterValuePair {
    public String mParameter, mValue;
    public ParameterValuePair(String parameter, String value) { mParameter = parameter; mValue = value; }
  }

  /** Replaces what is not allowed: by a space, or by an underscore where spaces are not allowed either. */
  public static class IllegalCharacterValueSanitizer implements ValueSanitizer {
    public static final int SPACE_OK = 1, OTHER_WHITESPACE_OK = 1 << 1, NON_7_BIT_ASCII_OK = 1 << 2, DQUOTE_OK = 1 << 3, SQUOTE_OK = 1 << 4, LT_OK = 1 << 5,
        GT_OK = 1 << 6, AMP_OK = 1 << 7, PCT_OK = 1 << 8, NUL_OK = 1 << 9, SCRIPT_URL_OK = 1 << 10;
    public static final int ALL_OK = 0x7ff, ALL_WHITESPACE_OK = SPACE_OK | OTHER_WHITESPACE_OK, ALL_ILLEGAL = 0,
        ALL_BUT_NUL_LEGAL = ALL_OK & ~NUL_OK, ALL_BUT_WHITESPACE_LEGAL = ALL_OK & ~(ALL_WHITESPACE_OK | NUL_OK), URL_LEGAL = NON_7_BIT_ASCII_OK | DQUOTE_OK
        | SQUOTE_OK | AMP_OK | PCT_OK | SCRIPT_URL_OK, URL_AND_SPACE_LEGAL = URL_LEGAL | SPACE_OK, AMP_LEGAL = AMP_OK, AMP_AND_SPACE_LEGAL = AMP_OK | SPACE_OK,
        SPACE_LEGAL = SPACE_OK, ALL_BUT_NUL_AND_ANGLE_BRACKETS_LEGAL = ALL_OK & ~(NUL_OK | LT_OK | GT_OK);
    private final int flags;

    public IllegalCharacterValueSanitizer(int flags) { this.flags = flags; }

    private boolean legal(char c) {
      int need;
      switch (c) {
        case ' ': need = SPACE_OK; break;
        case '\t': case '\f': case '\n': case '\r': case 11: need = OTHER_WHITESPACE_OK; break;
        case '"': need = DQUOTE_OK; break;
        case '\'': need = SQUOTE_OK; break;
        case '<': need = LT_OK; break;
        case '>': need = GT_OK; break;
        case '&': need = AMP_OK; break;
        case '%': need = PCT_OK; break;
        case 0: need = NUL_OK; break;
        default: return c >= 32 && c < 127 || c >= 128 && (flags & NON_7_BIT_ASCII_OK) != 0;
      }
      return (flags & need) != 0;
    }

    @Override public String sanitize(String value) {
      if (value == null) return null;
      if ((flags & SCRIPT_URL_OK) == 0) {
        String lower = value.toLowerCase(java.util.Locale.ROOT);
        if (lower.startsWith("javascript:") || lower.startsWith("vbscript:")) return "";
      }
      if ((flags & (SPACE_OK | OTHER_WHITESPACE_OK)) == 0) value = value.replaceAll("^[ \t\f\n\r\u000b]+|[ \t\f\n\r\u000b]+$", "");
      StringBuilder out = new StringBuilder(value.length());
      for (int i = 0; i < value.length(); i++) {
        char c = value.charAt(i);
        out.append(legal(c) ? c : (flags & SPACE_OK) != 0 ? ' ' : '_');
      }
      return out.toString();
    }
  }

  private final HashMap<String, ValueSanitizer> known = new HashMap<>();
  private final HashMap<String, String> values = new HashMap<>();
  private final ArrayList<ParameterValuePair> list = new ArrayList<>();
  private boolean unknown, first;
  private ValueSanitizer others = getAllIllegal();

  public UrlQuerySanitizer() {}
  public UrlQuerySanitizer(String url) { setAllowUnregisteredParamaters(true); parseUrl(url); }

  private static ValueSanitizer of(int flags) { return new IllegalCharacterValueSanitizer(flags); }
  public static final ValueSanitizer getAllIllegal() { return of(IllegalCharacterValueSanitizer.ALL_ILLEGAL); }
  public static final ValueSanitizer getAllButNulLegal() { return of(IllegalCharacterValueSanitizer.ALL_BUT_NUL_LEGAL); }
  public static final ValueSanitizer getAllButWhitespaceLegal() { return of(IllegalCharacterValueSanitizer.ALL_BUT_WHITESPACE_LEGAL); }
  public static final ValueSanitizer getUrlLegal() { return of(IllegalCharacterValueSanitizer.URL_LEGAL); }
  public static final ValueSanitizer getUrlAndSpaceLegal() { return of(IllegalCharacterValueSanitizer.URL_AND_SPACE_LEGAL); }
  public static final ValueSanitizer getAmpLegal() { return of(IllegalCharacterValueSanitizer.AMP_LEGAL); }
  public static final ValueSanitizer getAmpAndSpaceLegal() { return of(IllegalCharacterValueSanitizer.AMP_AND_SPACE_LEGAL); }
  public static final ValueSanitizer getSpaceLegal() { return of(IllegalCharacterValueSanitizer.SPACE_LEGAL); }
  public static final ValueSanitizer getAllButNulAndAngleBracketsLegal() { return of(IllegalCharacterValueSanitizer.ALL_BUT_NUL_AND_ANGLE_BRACKETS_LEGAL); }

  public ValueSanitizer getUnregisteredParameterValueSanitizer() { return others; }
  public void setUnregisteredParameterValueSanitizer(ValueSanitizer sanitizer) { others = sanitizer; }

  public void parseUrl(String url) {
    int mark = url.indexOf('?');
    parseQuery(mark < 0 ? "" : url.substring(mark + 1));
  }
  public void parseQuery(String query) {
    clear();
    for (String part : query.split("&")) {
      if (part.isEmpty()) continue;
      int at = part.indexOf('=');
      if (at < 0) parseEntry(part, "");
      else parseEntry(part.substring(0, at), part.substring(at + 1));
    }
  }
  protected void parseEntry(String parameter, String value) {
    String name = unescape(parameter);
    ValueSanitizer s = getEffectiveValueSanitizer(name);
    if (s != null) addSanitizedEntry(name, s.sanitize(unescape(value)));
  }
  protected void addSanitizedEntry(String parameter, String value) {
    list.add(new ParameterValuePair(parameter, value));
    if (!first || !values.containsKey(parameter)) values.put(parameter, value);
  }
  public ValueSanitizer getValueSanitizer(String parameter) { return known.get(parameter); }
  public ValueSanitizer getEffectiveValueSanitizer(String parameter) {
    ValueSanitizer s = getValueSanitizer(parameter);
    return s == null && unknown ? others : s;
  }

  public Set<String> getParameterSet() { return new HashSet<>(values.keySet()); }
  public List<ParameterValuePair> getParameterList() { return list; }
  public boolean hasParameter(String parameter) { return values.containsKey(parameter); }
  public String getValue(String parameter) { return values.get(parameter); }
  public void registerParameter(String parameter, ValueSanitizer valueSanitizer) {
    if (valueSanitizer == null) known.remove(parameter); else known.put(parameter, valueSanitizer);
  }
  public void registerParameters(String[] parameters, ValueSanitizer valueSanitizer) { for (String p : parameters) known.put(p, valueSanitizer); }
  public void setAllowUnregisteredParamaters(boolean allow) { unknown = allow; }
  public boolean getAllowUnregisteredParamaters() { return unknown; }
  public void setPreferFirstRepeatedParameter(boolean prefer) { first = prefer; }
  public boolean getPreferFirstRepeatedParameter() { return first; }
  protected void clear() { values.clear(); list.clear(); }

  public String unescape(String string) {
    if (string.indexOf('%') < 0 && string.indexOf('+') < 0) return string;
    java.io.ByteArrayOutputStream bytes = new java.io.ByteArrayOutputStream();
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < string.length(); i++) {
      char c = string.charAt(i);
      if (c == '%' && i + 2 < string.length() && isHexDigit(string.charAt(i + 1)) && isHexDigit(string.charAt(i + 2))) {
        bytes.write(decodeHexDigit(string.charAt(i + 1)) << 4 | decodeHexDigit(string.charAt(i + 2)));
        i += 2;
        continue;
      }
      flush(bytes, out);
      out.append(c == '+' ? ' ' : c);
    }
    flush(bytes, out);
    return out.toString();
  }
  private static void flush(java.io.ByteArrayOutputStream bytes, StringBuilder out) {
    if (bytes.size() == 0) return;
    out.append(new String(bytes.toByteArray(), java.nio.charset.StandardCharsets.UTF_8));
    bytes.reset();
  }
  protected boolean isHexDigit(char c) { return decodeHexDigit(c) >= 0; }
  protected int decodeHexDigit(char c) { return c >= '0' && c <= '9' ? c - '0' : c >= 'A' && c <= 'F' ? c - 'A' + 10 : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1; }
}
