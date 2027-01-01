package com.android.org.kxml2.io;

import java.io.IOException;
import java.io.OutputStream;
import java.io.OutputStreamWriter;
import java.io.Writer;
import java.nio.charset.Charset;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import org.xmlpull.v1.XmlSerializer;

/** The XmlSerializer that Xml.newSerializer() gives. */
public class KXmlSerializer implements XmlSerializer {
  private static final String INDENT = "http://xmlpull.org/v1/doc/features.html#indent-output";
  private static final class Element {
    final String namespace;
    final String prefix;
    final String name;
    final int spaces;
    final boolean[] mixed;
    Element(String namespace, String prefix, String name, int spaces, boolean[] mixed) {
      this.namespace = namespace;
      this.prefix = prefix;
      this.name = name;
      this.spaces = spaces;
      this.mixed = mixed;
    }
  }
  private Writer out;
  private Charset charset;
  private boolean pending, indent;
  private int made;
  private final List<Element> open = new ArrayList<>();
  private final List<String[]> spaces = new ArrayList<>(List.of(new String[]{"xml", "http://www.w3.org/XML/1998/namespace"}, new String[]{"", ""})); // prefix, uri
  private int declared = 2;

  public void setOutput(Writer out) {
    this.out = out;
    open.clear();
    pending = false;
    made = 0;
    while (spaces.size() > 2) spaces.remove(spaces.size() - 1);
    declared = 2;
  }
  public void setOutput(OutputStream out, String encoding) throws IOException {
    if (out == null) throw new IllegalArgumentException("os == null");
    setOutput(encoding == null ? new OutputStreamWriter(out, "UTF-8") : new OutputStreamWriter(out, encoding));
    charset = encoding == null ? null : Charset.forName(encoding);
  }
  public void setFeature(String feature, boolean on) {
    if (!INDENT.equals(feature)) throw new RuntimeException("Unsupported Feature: " + feature);
    indent = on;
  }
  public boolean getFeature(String feature) { return INDENT.equals(feature) && indent; }
  public void setProperty(String property, Object value) { throw new RuntimeException("Unsupported Property:" + value); }
  public Object getProperty(String property) { throw new RuntimeException("Unsupported property"); }

  public void startDocument(String encoding, Boolean standalone) throws IOException {
    out.write("<?xml version='1.0' ");
    if (encoding != null) charset = Charset.forName(encoding);
    if (charset != null) out.write("encoding='" + (encoding == null ? charset.name() : encoding) + "' ");
    if (standalone != null) out.write("standalone='" + (standalone ? "yes" : "no") + "' ");
    out.write("?>");
  }
  public void endDocument() throws IOException {
    while (!open.isEmpty()) endTag(open.get(open.size() - 1).namespace, open.get(open.size() - 1).name);
    flush();
  }
  public void flush() throws IOException { check(false); out.flush(); }

  /** Finishes the start tag being written. */
  private void check(boolean close) throws IOException {
    if (!pending) return;
    pending = false;
    declare();
    out.write(close ? " />" : ">");
  }
  private void declare() throws IOException {
    for (; declared < spaces.size(); declared++) {
      String[] space = spaces.get(declared);
      out.write(space[0].isEmpty() ? " xmlns=\"" : " xmlns:" + space[0] + "=\"");
      escape(space[1], '"');
      out.write('"');
    }
  }
  public void setPrefix(String prefix, String namespace) throws IOException {
    check(false);
    prefix = Objects.requireNonNullElse(prefix, "");
    namespace = Objects.requireNonNullElse(namespace, "");
    if (!prefix.equals(find(namespace, true, false))) spaces.add(new String[]{prefix, namespace});
  }
  public String getPrefix(String namespace, boolean create) { return find(namespace, false, create); }

  private String find(String namespace, boolean includeDefault, boolean create) {
    for (int i = spaces.size() - 1; i >= 0; i--) {
      String[] space = spaces.get(i);
      if (!space[1].equals(namespace) || !includeDefault && space[0].isEmpty()) continue;
      boolean hidden = false;
      for (int j = i + 1; j < spaces.size(); j++) hidden |= spaces.get(j)[0].equals(space[0]);
      if (!hidden) return space[0];
    }
    if (!create) return null;
    String prefix = namespace.isEmpty() ? "" : "n" + made++;
    spaces.add(new String[]{prefix, namespace});
    return prefix;
  }

  private void newline(int depth) throws IOException {
    out.write("\r\n");
    for (int i = 0; i < depth; i++) out.write("  ");
  }

  public XmlSerializer startTag(String namespace, String name) throws IOException {
    check(false);
    if (indent && !open.isEmpty() && !open.get(open.size() - 1).mixed[0]) { newline(open.size()); open.get(open.size() - 1).mixed[0] = false; }
    // Prefixes set just before this call belong to this element.
    int from = Math.max(2, Math.min(declared, spaces.size()));
    String prefix = namespace == null ? "" : find(namespace, true, true);
    open.add(new Element(namespace, prefix, name, from, new boolean[2]));
    if (open.size() > 1) open.get(open.size() - 2).mixed[1] = true;
    out.write('<');
    if (!prefix.isEmpty()) out.write(prefix + ":");
    out.write(name);
    pending = true;
    return this;
  }
  public XmlSerializer attribute(String namespace, String name, String value) throws IOException {
    if (!pending) throw new IllegalStateException("illegal position for attribute");
    String prefix = Objects.requireNonNullElse(namespace, "").isEmpty() ? "" : find(namespace, false, true);
    char quote = value.indexOf('"') < 0 ? '"' : '\'';
    out.write(' ');
    if (!prefix.isEmpty()) out.write(prefix + ":");
    out.write(name + "=" + quote);
    escape(value, quote);
    out.write(quote);
    return this;
  }
  public XmlSerializer endTag(String namespace, String name) throws IOException {
    Element last = open.isEmpty() ? null : open.get(open.size() - 1);
    if (last == null || !Objects.equals(last.namespace, namespace) || !last.name.equals(name))
      throw new IllegalArgumentException("</{" + namespace + "}" + name + "> does not match start");
    if (pending) check(true);
    else {
      if (indent && last.mixed[1] && !last.mixed[0]) newline(open.size() - 1);
      out.write("</" + (last.prefix.isEmpty() ? "" : last.prefix + ":") + name + ">");
    }
    open.remove(open.size() - 1);
    while (spaces.size() > last.spaces) spaces.remove(spaces.size() - 1);
    declared = spaces.size();
    return this;
  }
  public String getNamespace() { return open.isEmpty() ? null : open.get(open.size() - 1).namespace; }
  public String getName() { return open.isEmpty() ? null : open.get(open.size() - 1).name; }
  public int getDepth() { return open.size(); }

  private void content() throws IOException {
    check(false);
    if (!open.isEmpty()) open.get(open.size() - 1).mixed[0] = true;
  }
  public XmlSerializer text(String text) throws IOException { content(); escape(text, -1); return this; }
  public XmlSerializer text(char[] text, int start, int count) throws IOException { return text(new String(text, start, count)); }
  public void ignorableWhitespace(String text) throws IOException { content(); out.write(text); }
  public void cdsect(String data) throws IOException { content(); out.write("<![CDATA[" + data.replace("]]>", "]]]]><![CDATA[>") + "]]>"); }
  public void entityRef(String name) throws IOException { content(); out.write("&" + name + ";"); }
  public void comment(String text) throws IOException { check(false); out.write("<!--" + text + "-->"); }
  public void processingInstruction(String text) throws IOException { check(false); out.write("<?" + text + "?>"); }
  public void docdecl(String text) throws IOException { out.write("<!DOCTYPE" + text + ">"); }

  private void escape(String text, int quote) throws IOException {
    for (int i = 0; i < text.length(); i++) {
      char c = text.charAt(i);
      if (c == '\n' || c == '\r' || c == '\t') {
        if (quote == -1) out.write(c); else out.write("&#" + (int) c + ";");
      } else if (c == '&') out.write("&amp;");
      else if (c == '<') out.write("&lt;");
      else if (c == '>') out.write("&gt;");
      else if (c == quote) out.write(c == '"' ? "&quot;" : "&apos;");
      else if (c >= ' ' && c < 0xd800 || c >= 0xe000 && c <= 0xfffd) {
        if (charset == null || charset.newEncoder().canEncode(c)) out.write(c); else out.write("&#" + (int) c + ";");
      } else if (Character.isHighSurrogate(c) && i + 1 < text.length() && Character.isLowSurrogate(text.charAt(i + 1))) {
        out.write("&#" + Character.toCodePoint(c, text.charAt(++i)) + ";");
      } else throw new IllegalArgumentException("Illegal character (U+" + Integer.toHexString(c) + ")");
    }
  }
}
