package com.android.org.kxml2.io;

import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.PushbackInputStream;
import java.io.Reader;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserException;

/** The XmlPullParser that Xml.newPullParser() gives: namespaces when asked for, no validation, no DTD beyond internal entities. */
public class KXmlParser implements XmlPullParser {
  private static final int IGNORABLE = IGNORABLE_WHITESPACE, INSTRUCTION = PROCESSING_INSTRUCTION;
  private static final String NAMESPACES = FEATURE_PROCESS_NAMESPACES,
      REPORT = FEATURE_REPORT_NAMESPACE_ATTRIBUTES, RELAXED = "http://xmlpull.org/v1/doc/features.html#relaxed";
  private static final String XML_NS = "http://www.w3.org/XML/1998/namespace", XMLNS_NS = "http://www.w3.org/2000/xmlns/";

  private static final class Attribute {
    final String namespace;
    final String prefix;
    final String name;
    final String value;
    Attribute(String namespace, String prefix, String name, String value) {
      this.namespace = namespace;
      this.prefix = prefix;
      this.name = name;
      this.value = value;
    }
  }
  private static final class Element {
    final String raw;
    final String namespace;
    final String prefix;
    final String name;
    final int namespaces;
    Element(String raw, String namespace, String prefix, String name, int namespaces) {
      this.raw = raw;
      this.namespace = namespace;
      this.prefix = prefix;
      this.name = name;
      this.namespaces = namespaces;
    }
  }

  private Reader in;
  private String encoding;
  private final char[] buffer = new char[4096];
  private int at, end, line = 1, column = 1;
  private boolean namespaces, reportPrefixes, relaxed;
  private int event = START_DOCUMENT;
  private String text, name, prefix, namespace;
  private boolean empty, bare, unresolved, seenRoot;
  private final List<Attribute> attributes = new ArrayList<>();
  private final List<Element> open = new ArrayList<>();
  private final List<String[]> spaces = new ArrayList<>(); // prefix, uri
  private final Map<String, String> entities = new HashMap<>();
  private boolean ending; // the END_TAG just reported is still open

  private XmlPullParserException bad(String message) { return new XmlPullParserException(message, this, null); }

  public void setInput(Reader in) {
    reset();
    this.in = in;
    encoding = null;
  }
  public void setInput(InputStream in, String charset) throws XmlPullParserException {
    if (in == null) throw new IllegalArgumentException("is == null");
    reset();
    try {
      PushbackInputStream back = new PushbackInputStream(in, 1024);
      byte[] head = new byte[1024];
      int count = back.readNBytes(head, 0, head.length), skip = 0;
      int first = count < 4 ? 0 : (head[0] & 255) << 24 | (head[1] & 255) << 16 | (head[2] & 255) << 8 | head[3] & 255;
      String found = null;
      if (count >= 3 && first >>> 8 == 0xefbbbf) { found = "UTF-8"; skip = 3; }
      else if (first >>> 16 == 0xfeff) { found = "UTF-16BE"; skip = 2; }
      else if (first >>> 16 == 0xfffe) { found = "UTF-16LE"; skip = 2; }
      else if (first == 0x003c003f) found = "UTF-16BE";
      else if (first == 0x3c003f00) found = "UTF-16LE";
      else if (first == 0x3c3f786d) {
        String declaration = new String(head, 0, count, java.nio.charset.StandardCharsets.ISO_8859_1);
        declaration = declaration.substring(0, Math.max(0, declaration.indexOf("?>")));
        var named = java.util.regex.Pattern.compile("encoding\\s*=\\s*[\"']([^\"']+)[\"']").matcher(declaration);
        if (named.find()) found = named.group(1);
      }
      if (charset == null) charset = found == null ? "UTF-8" : found; else if (charset.startsWith("UTF-16") && skip == 3) skip = 0;
      back.unread(head, skip, count - skip);
      this.in = new InputStreamReader(back, charset);
      encoding = charset;
    } catch (IOException e) {
      throw new XmlPullParserException("Invalid stream or encoding: " + e, this, null);
    }
  }

  private void reset() {
    at = end = 0;
    line = column = 1;
    event = START_DOCUMENT;
    text = name = prefix = namespace = null;
    seenRoot = ending = empty = false;
    attributes.clear();
    open.clear();
    spaces.clear();
    entities.clear();
    entities.putAll(Map.of("amp", "&", "lt", "<", "gt", ">", "quot", "\"", "apos", "'"));
  }

  public void setFeature(String feature, boolean on) throws XmlPullParserException {
    if (NAMESPACES.equals(feature)) namespaces = on;
    else if (REPORT.equals(feature)) reportPrefixes = on;
    else if (RELAXED.equals(feature)) relaxed = on;
    else if (FEATURE_PROCESS_DOCDECL.equals(feature)) return; // internal entities are always read
    else throw new XmlPullParserException("unsupported feature: " + feature, this, null);
  }
  public boolean getFeature(String feature) {
    return NAMESPACES.equals(feature) ? namespaces : REPORT.equals(feature) ? reportPrefixes : RELAXED.equals(feature) && relaxed;
  }
  public void setProperty(String property, Object value) throws XmlPullParserException { throw new XmlPullParserException("unsupported property: " + property, this, null); }
  public Object getProperty(String property) { return null; }
  public void defineEntityReplacementText(String entity, String value) { entities.put(entity, value); }
  public String getInputEncoding() { return encoding; }

  // Characters

  private boolean more(int count) throws IOException {
    while (end - at < count) {
      System.arraycopy(buffer, at, buffer, 0, end - at);
      end -= at;
      at = 0;
      int read = in.read(buffer, end, buffer.length - end);
      if (read < 0) return false;
      end += read;
    }
    return true;
  }
  private int peek() throws IOException { return more(1) ? buffer[at] : -1; }
  /** Line ends arrive as \n, as XML asks. */
  private int read() throws IOException {
    if (!more(1)) return -1;
    int c = buffer[at++];
    if (c == '\r') {
      if (more(1) && buffer[at] == '\n') at++;
      c = '\n';
    }
    if (c == '\n') { line++; column = 1; } else column++;
    return c;
  }
  private boolean ahead(String text) throws IOException {
    if (!more(text.length())) return false;
    for (int i = 0; i < text.length(); i++) if (buffer[at + i] != text.charAt(i)) return false;
    return true;
  }
  private void skip(int count) throws IOException { for (int i = 0; i < count; i++) read(); }
  private void expect(char c) throws IOException, XmlPullParserException {
    int got = read();
    if (got != c) throw bad(got < 0 ? "Unexpected EOF" : "expected: '" + c + "' actual: '" + (char) got + "'");
  }
  private static boolean blank(int c) { return c == ' ' || c == '\t' || c == '\n' || c == '\r'; }
  private void skipBlank() throws IOException { while (blank(peek())) read(); }
  private String until(String close) throws IOException, XmlPullParserException {
    StringBuilder out = new StringBuilder();
    while (!ahead(close)) {
      int c = read();
      if (c < 0) throw bad("Unexpected EOF");
      out.append((char) c);
    }
    skip(close.length());
    return out.toString();
  }
  private static boolean nameChar(int c, boolean first) {
    return c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c == '_' || c == ':' || c >= 0xc0 && c != 0xffff
        || !first && (c >= '0' && c <= '9' || c == '-' || c == '.' || c == 0xb7);
  }
  private String readName() throws IOException, XmlPullParserException {
    if (!nameChar(peek(), true)) throw bad(peek() < 0 ? "Unexpected EOF" : "name expected");
    StringBuilder out = new StringBuilder();
    while (nameChar(peek(), false)) out.append((char) read());
    return out.toString();
  }

  // Events

  public int next() throws IOException, XmlPullParserException {
    StringBuilder all = null;
    while (true) {
      int kind = token(false);
      boolean content = kind == TEXT || kind == CDSECT || kind == ENTITY_REF;
      if (content) {
        if (unresolved) throw bad("unresolved: &" + name + ";");
        if (all == null) all = new StringBuilder();
        if (text != null) all.append(text);
      }
      if (!content && kind != COMMENT && kind != INSTRUCTION && kind != IGNORABLE && kind != DOCDECL) return event = kind;
      if (all == null || !markupOnly()) continue;
      if (all.length() == 0) { all = null; continue; }
      text = all.toString();
      name = prefix = namespace = null;
      return event = TEXT;
    }
  }

  /** Whether a tag or the end comes next, so that the text before it is complete. */
  private boolean markupOnly() throws IOException {
    int c = peek();
    return c < 0 || c == '<' && !ahead("<!--") && !ahead("<![CDATA[") && !ahead("<?");
  }

  public int nextToken() throws IOException, XmlPullParserException { return event = token(true); }

  private int token(boolean raw) throws IOException, XmlPullParserException {
    if (in == null) throw bad("setInput() must be called first.");
    if (ending) {
      Element last = open.remove(open.size() - 1);
      while (spaces.size() > last.namespaces) spaces.remove(spaces.size() - 1);
      ending = false;
    }
    if (event == START_TAG && empty) {
      empty = false;
      bare = true;
      return closeTag();
    }
    bare = false;
    text = name = prefix = namespace = null;
    unresolved = false;
    attributes.clear();
    int c = peek();
    if (c < 0) {
      if (!open.isEmpty() && !relaxed) throw bad("Unexpected EOF");
      if (!seenRoot && !relaxed) throw bad("Unexpected EOF: no root element");
      return END_DOCUMENT;
    }
    if (c == '<') {
      if (ahead("<!--")) { skip(4); text = until("-->"); return COMMENT; }
      if (ahead("<![CDATA[")) { skip(9); text = until("]]>"); return CDSECT; }
      if (ahead("<!")) { skip(2); return doctype(); }
      if (ahead("<?")) {
        skip(2);
        String body = until("?>");
        if (body.startsWith("xml") && (body.length() == 3 || blank(body.charAt(3)))) return token(raw); // the declaration is no event
        text = body;
        return INSTRUCTION;
      }
      if (ahead("</")) {
        skip(2);
        String raws = readName();
        skipBlank();
        expect('>');
        if (open.isEmpty()) throw bad("read '/" + raws + "' but no tags were open");
        if (!open.get(open.size() - 1).raw.equals(raws)) throw bad("expected: /" + open.get(open.size() - 1).raw + " read: " + raws);
        return closeTag();
      }
      return openTag();
    }
    if (c == '&') {
      read();
      String entity = until(";");
      String value = resolve(entity);
      name = entity;
      text = value;
      unresolved = value == null;
      return ENTITY_REF;
    }
    StringBuilder out = new StringBuilder();
    boolean blank = true;
    for (; (c = peek()) >= 0 && c != '<' && c != '&'; ) {
      c = read();
      blank &= blank(c);
      out.append((char) c);
    }
    text = out.toString();
    if (open.isEmpty()) {
      if (!blank && !relaxed) throw bad("Unexpected token");
      return IGNORABLE;
    }
    return TEXT;
  }

  private String resolve(String entity) throws XmlPullParserException {
    if (entity.startsWith("#")) {
      try {
        int code = entity.startsWith("#x") ? Integer.parseInt(entity.substring(2), 16) : Integer.parseInt(entity.substring(1));
        return new String(Character.toChars(code));
      } catch (IllegalArgumentException e) { throw bad("Invalid character reference: &" + entity); }
    }
    return entities.get(entity);
  }

  private int closeTag() {
    Element last = open.get(open.size() - 1);
    name = last.name;
    prefix = last.prefix;
    namespace = last.namespace;
    text = null;
    ending = true;
    return END_TAG;
  }

  private int openTag() throws IOException, XmlPullParserException {
    expect('<');
    if (open.isEmpty() && seenRoot && !relaxed) throw bad("Unexpected token: a second root element");
    String raw = readName();
    List<String[]> found = new ArrayList<>();
    while (true) {
      boolean gap = blank(peek());
      skipBlank();
      int c = peek();
      if (c == '/') { read(); expect('>'); empty = true; break; }
      if (c == '>') { read(); break; }
      if (c < 0) throw bad("Unexpected EOF");
      if (!gap && !relaxed) throw bad("whitespace expected before an attribute");
      String key = readName();
      skipBlank();
      if (peek() != '=') {
        if (!relaxed) throw bad("Attr.value missing f. " + key);
        found.add(new String[]{key, key});
        continue;
      }
      read();
      skipBlank();
      int quote = peek();
      if (quote == '"' || quote == '\'') read();
      else if (relaxed) quote = ' ';
      else throw bad("attr value delimiter missing!");
      StringBuilder value = new StringBuilder();
      for (; ; ) {
        c = peek();
        if (c == quote || quote == ' ' && (blank(c) || c == '>')) break;
        if (c < 0) throw bad("Unexpected EOF");
        if (c == '<' && !relaxed) throw bad("Illegal: \"<\" inside attribute value");
        c = read();
        if (c == '&') {
          String entity = until(";"), known = resolve(entity);
          if (known == null) throw bad("unresolved: &" + entity + ";");
          value.append(known);
        } else value.append(blank(c) ? ' ' : (char) c);
      }
      if (quote != ' ') read();
      for (String[] other : found) if (other[0].equals(key) && !relaxed) throw bad("Duplicate attribute: " + key);
      found.add(new String[]{key, value.toString()});
    }
    seenRoot = true;
    int before = spaces.size();
    if (namespaces) for (String[] a : found) {
      if (a[0].equals("xmlns")) spaces.add(new String[]{null, a[1]});
      else if (a[0].startsWith("xmlns:")) spaces.add(new String[]{a[0].substring(6), a[1]});
    }
    for (String[] a : found) {
      if (namespaces && (a[0].equals("xmlns") || a[0].startsWith("xmlns:"))) {
        if (reportPrefixes) attributes.add(new Attribute(XMLNS_NS, a[0].equals("xmlns") ? null : "xmlns", a[0].substring(a[0].indexOf(':') + 1), a[1]));
        continue;
      }
      String p = split(a[0]);
      attributes.add(p == null ? new Attribute("", null, a[0], a[1]) : new Attribute(uri(p), p, a[0].substring(p.length() + 1), a[1]));
    }
    prefix = split(raw);
    name = prefix == null ? raw : raw.substring(prefix.length() + 1);
    namespace = !namespaces ? "" : prefix != null ? uri(prefix) : Objects.requireNonNullElse(getNamespace(null), "");
    open.add(new Element(raw, namespace, prefix, name, before));
    return START_TAG;
  }

  private String split(String raw) { return namespaces && raw.indexOf(':') > 0 ? raw.substring(0, raw.indexOf(':')) : null; }

  private String uri(String prefix) throws XmlPullParserException {
    String uri = getNamespace(prefix);
    if (uri != null) return uri;
    if (relaxed) return "";
    throw bad("undefined prefix: " + prefix);
  }

  private int doctype() throws IOException, XmlPullParserException {
    StringBuilder out = new StringBuilder();
    int depth = 0, quote = 0;
    for (int c; ; out.append((char) c)) {
      c = read();
      if (c < 0) throw bad("Unexpected EOF");
      if (quote != 0) { if (c == quote) quote = 0; }
      else if (c == '"' || c == '\'') quote = c;
      else if (c == '[' || c == '<') depth++;
      else if (c == ']') depth--;
      else if (c == '>') { if (depth == 0) break; depth--; }
    }
    text = out.toString();
    if (!text.startsWith("DOCTYPE")) throw bad("Unexpected markup declaration");
    text = text.substring(7);
    var entity = java.util.regex.Pattern.compile("<!ENTITY\\s+([^\\s%]+)\\s+(?:\"([^\"]*)\"|'([^']*)')\\s*>").matcher(text);
    while (entity.find()) entities.putIfAbsent(entity.group(1), entity.group(2) != null ? entity.group(2) : entity.group(3));
    return DOCDECL;
  }

  public int nextTag() throws IOException, XmlPullParserException {
    int kind = next();
    if (kind == TEXT && isWhitespace()) kind = next();
    if (kind != END_TAG && kind != START_TAG) throw bad("unexpected type");
    return kind;
  }
  public String nextText() throws IOException, XmlPullParserException {
    if (event != START_TAG) throw bad("precondition: START_TAG");
    int kind = next();
    String result = "";
    if (kind == TEXT) { result = text; kind = next(); }
    if (kind != END_TAG) throw bad("END_TAG expected");
    return result;
  }
  public void require(int type, String namespace, String name) throws IOException, XmlPullParserException {
    if (type != event || namespace != null && !namespace.equals(this.namespace) || name != null && !name.equals(this.name))
      throw bad("expected: " + TYPES[type] + " {" + namespace + "}" + name);
  }

  // State

  public int getEventType() { return event; }
  public int getDepth() { return open.size(); }
  public String getName() { return name; }
  public String getPrefix() { return prefix; }
  public String getNamespace() { return namespace; }
  public String getText() { return event < TEXT ? null : text; }
  public char[] getTextCharacters(int[] range) {
    String now = getText();
    if (now == null) { range[0] = range[1] = -1; return null; }
    range[0] = 0;
    range[1] = now.length();
    return now.toCharArray();
  }
  public boolean isWhitespace() throws XmlPullParserException {
    if (event != TEXT && event != IGNORABLE && event != CDSECT) throw bad("Wrong event type");
    return text.chars().allMatch(KXmlParser::blank);
  }
  public boolean isEmptyElementTag() throws XmlPullParserException {
    if (event != START_TAG) throw bad("Wrong event type");
    return empty;
  }
  public int getLineNumber() { return line; }
  public int getColumnNumber() { return column; }
  private String describe() {
    StringBuilder out = new StringBuilder(event < TYPES.length ? TYPES[event] : "unknown").append(' ');
    if (event == START_TAG || event == END_TAG) {
      out.append(event == END_TAG ? "</" : "<").append(prefix == null ? "" : "{" + namespace + "}" + prefix + ":").append(name);
      for (Attribute a : attributes) out.append(' ').append(a.prefix == null ? "" : "{" + a.namespace + "}" + a.prefix + ":").append(a.name).append("='").append(a.value).append('\'');
      out.append('>');
    } else if (event >= TEXT && text != null) out.append(text.length() > 16 ? text.substring(0, 16) + "..." : text);
    return out.append('@').append(line).append(':').append(column).append(" in ").append(in).toString();
  }
  public String getPositionDescription() { return describe(); }

  public String getNamespace(String prefix) {
    if ("xml".equals(prefix)) return XML_NS;
    if ("xmlns".equals(prefix)) return XMLNS_NS;
    for (int i = spaces.size() - 1; i >= 0; i--) if (Objects.equals(spaces.get(i)[0], prefix)) return spaces.get(i)[1];
    return null;
  }
  public int getNamespaceCount(int depth) {
    if (depth > open.size()) throw new IndexOutOfBoundsException(depth);
    return depth == open.size() ? spaces.size() : open.get(depth).namespaces;
  }
  public String getNamespacePrefix(int index) { return spaces.get(index)[0]; }
  public String getNamespaceUri(int index) { return spaces.get(index)[1]; }

  /** An empty element still shows its attributes at its end. */
  public int getAttributeCount() { return event == START_TAG || event == END_TAG && bare ? attributes.size() : -1; }
  public String getAttributeName(int i) { return attributes.get(i).name; }
  public String getAttributeNamespace(int i) { return attributes.get(i).namespace; }
  public String getAttributePrefix(int i) { return attributes.get(i).prefix; }
  public String getAttributeType(int i) { return "CDATA"; }
  public boolean isAttributeDefault(int i) { return false; }
  public String getAttributeValue(int i) { return attributes.get(i).value; }
  public String getAttributeValue(String namespace, String name) {
    for (Attribute a : attributes) if (a.name.equals(name) && (namespace == null || a.namespace.equals(namespace))) return a.value;
    return null;
  }
}
