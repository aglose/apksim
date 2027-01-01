package org.apache.harmony.xml;

import java.io.*;
import java.nio.charset.*;
import org.xml.sax.*;
import org.xml.sax.helpers.LocatorImpl;

/** Xerces locates an element after its tag, in UTF-16 units starting at one. Expat locates
 * the opening bracket in code points starting at zero. Follow the scanner through its read-ahead,
 * retaining at most a fixed window even across a long text node, attribute or comment. */
final class XmlPositions extends FilterReader {
  private final char[] pending = new char[16384];
  private int head, size, line = 1, column, units, tagLine = 1, tagColumn;
  private boolean first = true, emptyEnd;
  private char last;
  private int refLine, refColumn, attrLine, attrColumn;
  private char quote;
  private boolean inTag, afterSpace;

  private XmlPositions(Reader reader) { super(reader); }

  static XmlPositions forInput(InputSource in) throws IOException {
    if (in.getCharacterStream() != null) return new XmlPositions(in.getCharacterStream());
    // Leave the declaration and encoding detection to Xerces unless the caller specified one.
    if (in.getEncoding() == null || !Charset.isSupported(in.getEncoding())) return null;
    InputStream bytes = in.getByteStream();
    Charset charset = Charset.forName(in.getEncoding());
    if (charset.equals(StandardCharsets.UTF_16)) {
      PushbackInputStream peek = new PushbackInputStream(bytes, 2);
      byte[] start = peek.readNBytes(2);
      peek.unread(start);
      if (start.length == 2 && start[1] == 0) charset = StandardCharsets.UTF_16LE;
      bytes = peek;
    }
    // A decoding error is an invalid XML character. Let the scanner reach it in order, after
    // delivering any earlier callbacks, instead of throwing on a read ahead of the document.
    CharsetDecoder decoder = charset.newDecoder().onMalformedInput(CodingErrorAction.REPLACE)
        .onUnmappableCharacter(CodingErrorAction.REPLACE).replaceWith("\u0000");
    return new XmlPositions(new InputStreamReader(bytes, decoder));
  }

  @Override public int read(char[] chars, int off, int len) throws IOException {
    int count = super.read(chars, off, Math.min(len, pending.length / 2));
    if (first && count > 0) {
      first = false;
      if (chars[off] == '\ufeff') {
        column++;
        if (--count == 0) return read(chars, off, len);
        System.arraycopy(chars, off + 1, chars, off, count);
      }
    }
    for (int i = 0; i < count; i++) {
      if (size == pending.length) advance();
      pending[(head + size++) % pending.length] = chars[off + i];
    }
    return count;
  }

  @Override public int read() throws IOException {
    char[] one = new char[1];
    return read(one, 0, 1) < 0 ? -1 : one[0];
  }

  private void advance() {
    char c = pending[head];
    head = (head + 1) % pending.length;
    size--;
    if (c == '&') { refLine = line; refColumn = column; }
    if (c == '<') { tagLine = line; tagColumn = column; inTag = true; quote = 0; }
    if (inTag) {
      if (quote != 0) {
        if (c == quote) quote = 0;
      } else if (c == '>' || c == '/') inTag = false;
      else if (c == '\'' || c == '"') quote = c;
      else if (afterSpace && !Character.isWhitespace(c) && c != '=') { attrLine = line; attrColumn = column; }
      afterSpace = quote == 0 && Character.isWhitespace(c);
    }
    if (c == '\r' || c == '\n') {
      if (c != '\n' || last != '\r') line++;
      column = units = 0;
    } else {
      units++;
      if (!Character.isLowSurrogate(c)) column++;
    }
    emptyEnd = c == '>' && last == '/';
    last = c;
  }

  void locate(Locator scanner, LocatorImpl out, boolean tag, boolean end) {
    int row = scanner.getLineNumber(), offset = scanner.getColumnNumber() - 1;
    while (size > 0 && (line < row || line == row && units < offset)) advance();
    // Both events of <a/> have the same Xerces location. Expat's end is just after the slash and bracket.
    if (end && emptyEnd) tag = false;
    out.setLineNumber(tag ? tagLine : line);
    out.setColumnNumber(tag ? tagColumn : column);
  }

  void tag(LocatorImpl out) { out.setLineNumber(tagLine); out.setColumnNumber(tagColumn); }
  void reference(LocatorImpl out) { out.setLineNumber(refLine); out.setColumnNumber(refColumn); }
  void attribute(LocatorImpl out) { out.setLineNumber(attrLine); out.setColumnNumber(attrColumn); }

  void entity(LocatorImpl out) {
    // The scanner changes to the replacement's own coordinates for the duration of the entity.
    while (size > 0 && pending[head] != '&') advance();
    out.setLineNumber(line);
    out.setColumnNumber(column);
    if (size > 0) advance();
  }

  void finish(LocatorImpl out) {
    while (size > 0) advance();
    out.setLineNumber(line);
    out.setColumnNumber(column);
  }
}
