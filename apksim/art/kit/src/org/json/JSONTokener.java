package org.json;

/** Reads JSON, and the looser forms Android accepts: comments, single quotes, no quotes, ; for a comma and = or => for a colon. */
public class JSONTokener {
  private final String in;
  private int pos;

  public JSONTokener(String in) { this.in = in != null && in.startsWith("\ufeff") ? in.substring(1) : in; }

  public Object nextValue() throws JSONException {
    int c = clean();
    switch (c) {
      case -1: throw syntaxError("End of input");
      case '{': return object();
      case '[': return array();
      case '\'': case '"': return nextString((char) c);
      default:
        pos--;
        return literal();
    }
  }

  /** The next character that is no space or comment, or -1. */
  private int clean() throws JSONException {
    while (pos < in.length()) {
      int c = in.charAt(pos++);
      switch (c) {
        case '\t': case ' ': case '\n': case '\r': continue;
        case '/':
          if (pos == in.length()) return c;
          char next = in.charAt(pos);
          if (next == '*') {
            int end = in.indexOf("*/", ++pos);
            if (end < 0) throw syntaxError("Unterminated comment");
            pos = end + 2;
            continue;
          }
          if (next != '/') return c;
          pos++;
          line();
          continue;
        case '#': line(); continue;
        default: return c;
      }
    }
    return -1;
  }

  private void line() {
    while (pos < in.length()) {
      char c = in.charAt(pos);
      if (c == '\r' || c == '\n') { pos++; return; }
      pos++;
    }
  }

  public String nextString(char quote) throws JSONException {
    StringBuilder out = null;
    int start = pos;
    while (pos < in.length()) {
      int c = in.charAt(pos++);
      if (c == quote) {
        if (out == null) return new String(in.substring(start, pos - 1));
        return out.append(in, start, pos - 1).toString();
      }
      if (c != '\\') continue;
      if (pos == in.length()) throw syntaxError("Unterminated escape sequence");
      if (out == null) out = new StringBuilder();
      out.append(in, start, pos - 1);
      out.append(escape());
      start = pos;
    }
    throw syntaxError("Unterminated string");
  }

  private char escape() throws JSONException {
    char c = in.charAt(pos++);
    switch (c) {
      case 'u':
        if (pos + 4 > in.length()) throw syntaxError("Unterminated escape sequence");
        String hex = in.substring(pos, pos + 4);
        pos += 4;
        try { return (char) Integer.parseInt(hex, 16); }
        catch (NumberFormatException e) { throw syntaxError("Invalid escape sequence: " + hex); }
      case 't': return '\t';
      case 'b': return '\b';
      case 'n': return '\n';
      case 'r': return '\r';
      case 'f': return '\f';
      default: return c;
    }
  }

  private Object literal() throws JSONException {
    String text = until("{}[]/\\:,=;# \t\f");
    if (text.isEmpty()) throw syntaxError("Expected literal value");
    if ("null".equalsIgnoreCase(text)) return JSONObject.NULL;
    if ("true".equalsIgnoreCase(text)) return Boolean.TRUE;
    if ("false".equalsIgnoreCase(text)) return Boolean.FALSE;
    if (text.indexOf('.') < 0) {
      int base = 10;
      String digits = text;
      if (digits.startsWith("0x") || digits.startsWith("0X")) { digits = digits.substring(2); base = 16; }
      else if (digits.startsWith("0") && digits.length() > 1) { digits = digits.substring(1); base = 8; }
      try {
        long value = Long.parseLong(digits, base);
        if (value <= Integer.MAX_VALUE && value >= Integer.MIN_VALUE) return (int) value;
        return value;
      } catch (NumberFormatException e) { /* a real number, or text without quotes */ }
    }
    try { return Double.valueOf(text); } catch (NumberFormatException e) { return new String(text); }
  }

  private String until(String excluded) {
    int start = pos;
    for (; pos < in.length(); pos++) {
      char c = in.charAt(pos);
      if (c == '\r' || c == '\n' || excluded.indexOf(c) >= 0) break;
    }
    return in.substring(start, pos);
  }

  private JSONObject object() throws JSONException {
    JSONObject result = new JSONObject();
    int first = clean();
    if (first == '}') return result;
    if (first != -1) pos--;
    while (true) {
      Object name = nextValue();
      if (!(name instanceof String)) {
        if (name == JSONObject.NULL) throw syntaxError("Names cannot be null");
        throw syntaxError("Names must be strings, but " + name + " is of type " + name.getClass().getName());
      }
      int separator = clean();
      if (separator != ':' && separator != '=') throw syntaxError("Expected ':' after " + name);
      if (pos < in.length() && in.charAt(pos) == '>') pos++;
      result.put((String) name, nextValue());
      switch (clean()) {
        case '}': return result;
        case ';': case ',': continue;
        default: throw syntaxError("Unterminated object");
      }
    }
  }

  private JSONArray array() throws JSONException {
    JSONArray result = new JSONArray();
    boolean trailing = false;
    while (true) {
      switch (clean()) {
        case -1: throw syntaxError("Unterminated array");
        case ']':
          if (trailing) result.put((Object) null);
          return result;
        case ',': case ';':
          result.put((Object) null); // a value left out
          trailing = true;
          continue;
        default: pos--;
      }
      result.put(nextValue());
      switch (clean()) {
        case ']': return result;
        case ',': case ';': trailing = true; continue;
        default: throw syntaxError("Unterminated array");
      }
    }
  }

  public JSONException syntaxError(String message) { return new JSONException(message + this); }
  @Override public String toString() { return " at character " + pos + " of " + in; }

  public boolean more() { return pos < in.length(); }
  public char next() { return pos < in.length() ? in.charAt(pos++) : '\0'; }
  public char next(char c) throws JSONException {
    char found = next();
    if (found != c) throw syntaxError("Expected " + c + " but was " + found);
    return found;
  }
  public char nextClean() throws JSONException { int c = clean(); return c == -1 ? '\0' : (char) c; }
  public String next(int length) throws JSONException {
    if (pos + length > in.length()) throw syntaxError(length + " is out of bounds");
    String text = in.substring(pos, pos + length);
    pos += length;
    return text;
  }
  public String nextTo(String excluded) {
    if (excluded == null) throw new NullPointerException("excluded == null");
    return until(excluded).trim();
  }
  public String nextTo(char excluded) { return until(String.valueOf(excluded)).trim(); }
  public void skipPast(String thru) {
    int start = in.indexOf(thru, pos);
    pos = start < 0 ? in.length() : start + thru.length();
  }
  public char skipTo(char to) {
    int index = in.indexOf(to, pos);
    if (index < 0) return '\0';
    pos = index;
    return to;
  }
  public void back() { if (--pos < 0) pos = 0; }
  public static int dehexchar(char hex) {
    return hex >= '0' && hex <= '9' ? hex - '0' : hex >= 'A' && hex <= 'F' ? hex - 'A' + 10 : hex >= 'a' && hex <= 'f' ? hex - 'a' + 10 : -1;
  }
}
