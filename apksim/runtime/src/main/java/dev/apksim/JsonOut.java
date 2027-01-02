package dev.apksim;

/**
 * A JSON writer for the `ui` commands' replies (Inspect): one line, no spaces, commas kept by a depth stack. Not a
 * general library: the callers write well-formed sequences (a key before each value in an object).
 */
final class JsonOut {
  final StringBuilder b;
  /** At i: the container at depth i already has a member. Grows with the nesting (a tree level is two containers). */
  private boolean[] hasMember = new boolean[64];
  private int depth;
  private boolean afterKey;

  JsonOut(int capacity) {
    b = new StringBuilder(capacity);
  }

  private void comma() {
    if (afterKey) {
      afterKey = false;
      return;
    }
    if (hasMember[depth]) b.append(',');
    else hasMember[depth] = true;
  }

  private void open() {
    if (++depth == hasMember.length) hasMember = java.util.Arrays.copyOf(hasMember, depth * 2);
    hasMember[depth] = false;
  }

  JsonOut obj() {
    comma();
    b.append('{');
    open();
    return this;
  }

  JsonOut arr() {
    comma();
    b.append('[');
    open();
    return this;
  }

  JsonOut endObj() {
    depth--;
    b.append('}');
    return this;
  }

  JsonOut endArr() {
    depth--;
    b.append(']');
    return this;
  }

  /** A key: nearly always a constant or an id, but a name from the app (an attribute, a parameter) is escaped. */
  JsonOut key(String name) {
    comma();
    boolean plain = true;
    for (int i = 0, n = name.length(); i < n && plain; i++) {
      char c = name.charAt(i);
      plain = c >= 0x20 && c != '"' && c != '\\' && c < 0x7f;
    }
    if (plain) b.append('"').append(name).append('"');
    else quote(b, name);
    b.append(':');
    afterKey = true;
    return this;
  }

  JsonOut str(CharSequence s) {
    comma();
    if (s == null) b.append("null");
    else quote(b, s);
    return this;
  }

  JsonOut num(long v) {
    comma();
    b.append(v);
    return this;
  }

  /** A float with at most three decimals; whole values print as integers. */
  JsonOut num(float v) {
    comma();
    number(b, v);
    return this;
  }

  JsonOut bool(boolean v) {
    comma();
    b.append(v);
    return this;
  }

  /** Text that is already JSON (a cached object). */
  JsonOut raw(CharSequence json) {
    comma();
    b.append(json);
    return this;
  }

  JsonOut kv(String k, CharSequence v) {
    return key(k).str(v);
  }

  JsonOut kv(String k, long v) {
    return key(k).num(v);
  }

  JsonOut kv(String k, float v) {
    return key(k).num(v);
  }

  JsonOut kv(String k, boolean v) {
    return key(k).bool(v);
  }

  /** `"k":[a,b,c,d]`. */
  JsonOut ints(String k, int... v) {
    key(k);
    comma();
    b.append('[');
    for (int i = 0; i < v.length; i++) {
      if (i > 0) b.append(',');
      b.append(v[i]);
    }
    b.append(']');
    return this;
  }

  JsonOut floats(String k, float... v) {
    key(k);
    comma();
    b.append('[');
    for (int i = 0; i < v.length; i++) {
      if (i > 0) b.append(',');
      number(b, v[i]);
    }
    b.append(']');
    return this;
  }

  static void number(StringBuilder b, float v) {
    if (Float.isNaN(v) || Float.isInfinite(v)) {
      b.append("null");
    } else if (v == (int) v) {
      b.append((int) v);
    } else {
      double r = Math.round(v * 1000.0) / 1000.0;
      if (r == (long) r) b.append((long) r);
      else b.append(r);
    }
  }

  static void quote(StringBuilder b, CharSequence s) {
    b.append('"');
    for (int i = 0, n = s.length(); i < n; i++) {
      char c = s.charAt(i);
      switch (c) {
        case '"' -> b.append("\\\"");
        case '\\' -> b.append("\\\\");
        case '\n' -> b.append("\\n");
        case '\r' -> b.append("\\r");
        case '\t' -> b.append("\\t");
        default -> {
          // Control characters, and the line and paragraph separators some readers take for line ends.
          if (c < 0x20 || c == 0x2028 || c == 0x2029) {
            b.append("\\u");
            String h = Integer.toHexString(c);
            for (int k = h.length(); k < 4; k++) b.append('0');
            b.append(h);
          } else {
            b.append(c);
          }
        }
      }
    }
    b.append('"');
  }

  static String quote(CharSequence s) {
    StringBuilder b = new StringBuilder(s.length() + 2);
    quote(b, s);
    return b.toString();
  }

  @Override
  public String toString() {
    return b.toString();
  }
}
