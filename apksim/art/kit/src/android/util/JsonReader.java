package android.util;

import java.io.Closeable;
import java.io.EOFException;
import java.io.IOException;
import java.io.Reader;
import java.util.ArrayList;
import java.util.List;

public final class JsonReader implements Closeable {
  private static final int START = 0, ARRAY = 1, ARRAY_MORE = 2, OBJECT = 3, OBJECT_MORE = 4, NAMED = 5, DONE = 6, CLOSED = 7;
  private final Reader in;
  private final char[] buffer = new char[1024];
  private int at, end, line = 1, column = 1;
  private final List<Integer> scopes = new ArrayList<>();
  private boolean lenient;
  private JsonToken token;
  private String text; // of a name, string, number or literal
  private boolean quoted;

  public JsonReader(Reader in) {
    if (in == null) throw new NullPointerException("in == null");
    this.in = in;
    scopes.add(START);
  }
  public void setLenient(boolean lenient) { this.lenient = lenient; }
  public boolean isLenient() { return lenient; }

  private int scope() { return scopes.get(scopes.size() - 1); }
  private void scope(int next) { scopes.set(scopes.size() - 1, next); }

  private int read() throws IOException {
    if (at == end) {
      at = 0;
      end = in.read(buffer, 0, buffer.length);
      if (end <= 0) { end = 0; return -1; }
      if (line == 1 && column == 1 && buffer[0] == '\ufeff') { at++; return read(); }
    }
    char c = buffer[at++];
    if (c == '\n') { line++; column = 1; } else column++;
    return c;
  }
  private void back() { at--; column--; } // never over a line break

  private int skip() throws IOException {
    for (;;) {
      int c = read();
      if (c == ' ' || c == '\t' || c == '\n' || c == '\r') continue;
      if (c == '#') { strict(); line(); continue; }
      if (c == '/') {
        strict();
        c = read();
        if (c == '/') { line(); continue; }
        if (c != '*') throw syntax("Unexpected value");
        for (int last = 0; ; last = c) {
          c = read();
          if (c < 0) throw syntax("Unterminated comment");
          if (last == '*' && c == '/') break;
        }
        continue;
      }
      return c;
    }
  }
  private void line() throws IOException { for (int c; (c = read()) >= 0 && c != '\n' && c != '\r';) {} }
  private void strict() throws IOException { if (!lenient) throw syntax("Use JsonReader.setLenient(true) to accept malformed JSON"); }
  private IOException syntax(String message) { return new MalformedJsonException(message + " at line " + line + " column " + column); }

  public JsonToken peek() throws IOException {
    if (token != null) return token;
    int c;
    switch (scope()) {
      case START:
        c = skip();
        if (c < 0) throw new EOFException("End of input");
        scope(DONE);
        if (!lenient && c != '[' && c != '{') throw syntax("Expected JSON document to start with '[' or '{' but was " + (char) c);
        return value(c);
      case ARRAY: case ARRAY_MORE:
        c = skip();
        if (c == ']') { scopes.remove(scopes.size() - 1); return token = JsonToken.END_ARRAY; }
        if (scope() == ARRAY_MORE) {
          if (c == ';') strict(); else if (c != ',') throw syntax(c < 0 ? "End of input" : "Unterminated array");
          c = skip();
          if (c == ']') { strict(); back(); scope(ARRAY_MORE); text = null; return token = JsonToken.NULL; }
        }
        scope(ARRAY_MORE);
        if (c == ',' || c == ';') { strict(); back(); text = null; return token = JsonToken.NULL; }
        return value(c);
      case OBJECT: case OBJECT_MORE:
        c = skip();
        if (c == '}') { scopes.remove(scopes.size() - 1); return token = JsonToken.END_OBJECT; }
        if (scope() == OBJECT_MORE) {
          if (c == ';') strict(); else if (c != ',') throw syntax(c < 0 ? "End of input" : "Unterminated object");
          c = skip();
        }
        if (c == '"' || c == '\'') { if (c == '\'') strict(); text = string(c); }
        else {
          strict();
          text = bare(c);
          if (text.isEmpty()) throw syntax("Expected name");
        }
        scope(NAMED);
        return token = JsonToken.NAME;
      case NAMED:
        c = skip();
        if (c == '=') { strict(); c = read(); if (c != '>') back(); }
        else if (c != ':') throw syntax("Expected ':'");
        scope(OBJECT_MORE);
        return value(skip());
      case DONE:
        c = skip();
        if (c < 0) return token = JsonToken.END_DOCUMENT;
        strict();
        return value(c);
      default: throw new IllegalStateException("JsonReader is closed");
    }
  }

  private JsonToken value(int c) throws IOException {
    switch (c) {
      case -1: throw new EOFException("End of input");
      case '{': scopes.add(OBJECT); return token = JsonToken.BEGIN_OBJECT;
      case '[': scopes.add(ARRAY); return token = JsonToken.BEGIN_ARRAY;
      case '\'': strict(); // and as below
      case '"': text = string(c); quoted = true; return token = JsonToken.STRING;
      default:
        text = bare(c);
        quoted = false;
        if (text.isEmpty()) throw syntax("Expected literal value");
        if (text.equalsIgnoreCase("null")) return token = JsonToken.NULL;
        if (text.equalsIgnoreCase("true") || text.equalsIgnoreCase("false")) return token = JsonToken.BOOLEAN;
        if (number(text)) return token = JsonToken.NUMBER;
        strict();
        return token = JsonToken.STRING;
    }
  }

  private static boolean number(String s) {
    int i = 0, n = s.length();
    if (i < n && s.charAt(i) == '-') i++;
    int digits = i;
    while (i < n && s.charAt(i) >= '0' && s.charAt(i) <= '9') i++;
    if (i == digits || s.charAt(digits) == '0' && i > digits + 1) return false;
    if (i < n && s.charAt(i) == '.') {
      int from = ++i;
      while (i < n && s.charAt(i) >= '0' && s.charAt(i) <= '9') i++;
      if (i == from) return false;
    }
    if (i < n && (s.charAt(i) == 'e' || s.charAt(i) == 'E')) {
      i++;
      if (i < n && (s.charAt(i) == '+' || s.charAt(i) == '-')) i++;
      int from = i;
      while (i < n && s.charAt(i) >= '0' && s.charAt(i) <= '9') i++;
      if (i == from) return false;
    }
    return i == n;
  }

  private String bare(int c) throws IOException {
    StringBuilder out = new StringBuilder();
    for (; c >= 0; c = read()) {
      if ("/\\;#=".indexOf(c) >= 0) strict();
      if ("/\\;#={}[]:, \t\f\r\n".indexOf(c) >= 0) {
        if (c == '\n') { at--; line--; } else back();
        break;
      }
      out.append((char) c);
    }
    return out.toString();
  }

  private String string(int quote) throws IOException {
    StringBuilder out = new StringBuilder();
    for (;;) {
      int c = read();
      if (c < 0) throw syntax("Unterminated string");
      if (c == quote) return out.toString();
      if (c != '\\') { out.append((char) c); continue; }
      c = read();
      switch (c) {
        case -1: throw syntax("Unterminated escape sequence");
        case 'u':
          int code = 0;
          for (int i = 0; i < 4; i++) {
            int digit = Character.digit(read(), 16);
            if (digit < 0) throw syntax("\\u escape");
            code = code << 4 | digit;
          }
          out.append((char) code);
          break;
        case 't': out.append('\t'); break;
        case 'b': out.append('\b'); break;
        case 'n': out.append('\n'); break;
        case 'r': out.append('\r'); break;
        case 'f': out.append('\f'); break;
        default: out.append((char) c);
      }
    }
  }

  private void take(JsonToken wanted) throws IOException {
    if (peek() != wanted) throw new IllegalStateException("Expected " + wanted + " but was " + peek());
    token = null;
  }
  public void beginArray() throws IOException { take(JsonToken.BEGIN_ARRAY); }
  public void endArray() throws IOException { take(JsonToken.END_ARRAY); }
  public void beginObject() throws IOException { take(JsonToken.BEGIN_OBJECT); }
  public void endObject() throws IOException { take(JsonToken.END_OBJECT); }
  public boolean hasNext() throws IOException { return peek() != JsonToken.END_OBJECT && peek() != JsonToken.END_ARRAY; }
  public String nextName() throws IOException {
    if (peek() != JsonToken.NAME) throw new IllegalStateException("Expected a name but was " + peek());
    token = null;
    return text;
  }
  public String nextString() throws IOException {
    if (peek() != JsonToken.STRING && peek() != JsonToken.NUMBER) throw new IllegalStateException("Expected a string but was " + peek());
    token = null;
    return text;
  }
  public boolean nextBoolean() throws IOException {
    if (peek() != JsonToken.BOOLEAN) throw new IllegalStateException("Expected a boolean but was " + peek());
    token = null;
    return text.equalsIgnoreCase("true");
  }
  public void nextNull() throws IOException { take(JsonToken.NULL); }
  private void numeric(String what) throws IOException {
    if (peek() != JsonToken.STRING && peek() != JsonToken.NUMBER) throw new IllegalStateException("Expected " + what + " but was " + peek());
  }
  public double nextDouble() throws IOException {
    numeric("a double");
    double value = Double.parseDouble(text);
    token = null;
    return value;
  }
  public long nextLong() throws IOException {
    numeric("a long");
    long value;
    try { value = Long.parseLong(text); }
    catch (NumberFormatException e) {
      double real = Double.parseDouble(text);
      value = (long) real;
      if (value != real) throw new NumberFormatException(text);
    }
    token = null;
    return value;
  }
  public int nextInt() throws IOException {
    numeric("an int");
    int value;
    try { value = Integer.parseInt(text); }
    catch (NumberFormatException e) {
      double real = Double.parseDouble(text);
      value = (int) real;
      if (value != real) throw new NumberFormatException(text);
    }
    token = null;
    return value;
  }
  public void skipValue() throws IOException {
    int depth = 0;
    do {
      JsonToken next = peek();
      if (next == JsonToken.END_ARRAY && depth == 0 || next == JsonToken.END_OBJECT && depth == 0 || next == JsonToken.END_DOCUMENT)
        throw new IllegalStateException("No element left to skip");
      token = null;
      if (next == JsonToken.BEGIN_ARRAY || next == JsonToken.BEGIN_OBJECT) depth++;
      else if (next == JsonToken.END_ARRAY || next == JsonToken.END_OBJECT) depth--;
    } while (depth != 0);
  }
  @Override public void close() throws IOException {
    scopes.clear();
    scopes.add(CLOSED);
    token = null;
    in.close();
  }
  @Override public String toString() { return "JsonReader at line " + line + " column " + column; }
}
