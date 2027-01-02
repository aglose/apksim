package android.util;

import java.io.Closeable;
import java.io.IOException;
import java.io.Writer;
import java.util.ArrayList;
import java.util.List;

public final class JsonWriter implements Closeable {
  private static final char EMPTY_ARRAY = '[', ARRAY = ',', EMPTY_OBJECT = '{', OBJECT = ';', NAMED = ':', START = 's', DONE = 'd';
  private final Writer out;
  private final List<Character> scopes = new ArrayList<>();
  private String indent;
  private boolean lenient;

  public JsonWriter(Writer out) {
    if (out == null) throw new NullPointerException("out == null");
    this.out = out;
    scopes.add(START);
  }
  public void setIndent(String indent) { this.indent = indent.isEmpty() ? null : indent; }
  public void setLenient(boolean lenient) { this.lenient = lenient; }
  public boolean isLenient() { return lenient; }

  private char scope() { return scopes.get(scopes.size() - 1); }
  private void scope(char next) { scopes.set(scopes.size() - 1, next); }
  private void newline() throws IOException {
    if (indent == null) return;
    out.write("\n");
    for (int i = 1; i < scopes.size(); i++) out.write(indent);
  }

  private void before(boolean container) throws IOException {
    switch (scope()) {
      case START:
        if (!lenient && !container) throw new IllegalStateException("JSON must start with an array or an object.");
        scope(DONE);
        break;
      case EMPTY_ARRAY: scope(ARRAY); newline(); break;
      case ARRAY: out.append(','); newline(); break;
      case NAMED: out.append(indent == null ? ":" : ": "); scope(OBJECT); break;
      case DONE: throw new IllegalStateException("JSON must have only one top-level value.");
      default: throw new IllegalStateException("Nesting problem: " + scopes);
    }
  }
  private JsonWriter open(char scope, String bracket) throws IOException {
    before(true);
    scopes.add(scope);
    out.write(bracket);
    return this;
  }
  private JsonWriter close(char empty, char full, String bracket) throws IOException {
    char scope = scope();
    if (scope != empty && scope != full) throw new IllegalStateException("Nesting problem: " + scopes);
    scopes.remove(scopes.size() - 1);
    if (scope == full) newline();
    out.write(bracket);
    return this;
  }
  public JsonWriter beginArray() throws IOException { return open(EMPTY_ARRAY, "["); }
  public JsonWriter endArray() throws IOException { return close(EMPTY_ARRAY, ARRAY, "]"); }
  public JsonWriter beginObject() throws IOException { return open(EMPTY_OBJECT, "{"); }
  public JsonWriter endObject() throws IOException { return close(EMPTY_OBJECT, OBJECT, "}"); }

  public JsonWriter name(String name) throws IOException {
    if (name == null) throw new NullPointerException("name == null");
    if (scope() == OBJECT) out.write(","); else if (scope() != EMPTY_OBJECT) throw new IllegalStateException("Nesting problem: " + scopes);
    newline();
    scope(NAMED);
    string(name);
    return this;
  }
  public JsonWriter value(String value) throws IOException {
    if (value == null) return nullValue();
    before(false);
    string(value);
    return this;
  }
  public JsonWriter nullValue() throws IOException { before(false); out.write("null"); return this; }
  public JsonWriter value(boolean value) throws IOException { before(false); out.write(value ? "true" : "false"); return this; }
  public JsonWriter value(double value) throws IOException {
    if (!lenient && (Double.isNaN(value) || Double.isInfinite(value))) throw new IllegalArgumentException("Numeric values must be finite, but was " + value);
    before(false);
    out.append(Double.toString(value));
    return this;
  }
  public JsonWriter value(long value) throws IOException { before(false); out.write(Long.toString(value)); return this; }
  public JsonWriter value(Number value) throws IOException {
    if (value == null) return nullValue();
    String text = value.toString();
    if (!lenient && (text.equals("-Infinity") || text.equals("Infinity") || text.equals("NaN")))
      throw new IllegalArgumentException("Numeric values must be finite, but was " + value);
    before(false);
    out.append(text);
    return this;
  }

  private void string(String value) throws IOException {
    StringBuilder text = new StringBuilder("\"");
    for (int i = 0; i < value.length(); i++) {
      char c = value.charAt(i);
      switch (c) {
        case '"': case '\\': text.append('\\').append(c); break;
        case '\t': text.append("\\t"); break;
        case '\b': text.append("\\b"); break;
        case '\n': text.append("\\n"); break;
        case '\r': text.append("\\r"); break;
        case '\f': text.append("\\f"); break;
        default:
          if (c <= 0x1f || c == '\u2028' || c == '\u2029') text.append(String.format("\\u%04x", (int) c));
          else text.append(c);
      }
    }
    out.write(text.append('"').toString());
  }

  public void flush() throws IOException { out.flush(); }
  @Override public void close() throws IOException {
    out.close();
    if (scope() != DONE) throw new IOException("Incomplete document");
  }
}
