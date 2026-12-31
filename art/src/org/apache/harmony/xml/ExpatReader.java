package org.apache.harmony.xml;

import java.io.*;
import java.util.ArrayDeque;
import java.util.Objects;
import javax.xml.XMLConstants;
import javax.xml.parsers.*;
import org.xml.sax.*;
import org.xml.sax.ext.*;
import org.xml.sax.helpers.AttributesImpl;
import org.xml.sax.helpers.LocatorImpl;

/** Android's SAX reader contract over the JDK scanner. A new scanner for every parse keeps the
 * handlers independent when a callback starts another parse. No scanner is exposed to the guest. */
public final class ExpatReader implements XMLReader {
  private static final String FEATURES = "http://xml.org/sax/features/";
  private static final String LEXICAL = "http://xml.org/sax/properties/lexical-handler";
  private boolean namespaces = true, prefixes;
  private ContentHandler content;
  private DTDHandler dtd;
  private LexicalHandler lexical;
  private EntityResolver resolver;
  private ErrorHandler errors;

  @Override public boolean getFeature(String name) throws SAXNotRecognizedException {
    return switch (name) {
      case FEATURES + "namespaces" -> namespaces;
      case FEATURES + "namespace-prefixes" -> prefixes;
      case FEATURES + "string-interning" -> true;
      case FEATURES + "external-general-entities", FEATURES + "external-parameter-entities", FEATURES + "validation" -> false;
      default -> throw new SAXNotRecognizedException(name);
    };
  }
  @Override public void setFeature(String name, boolean value) throws SAXNotRecognizedException, SAXNotSupportedException {
    switch (name) {
      case FEATURES + "namespaces" -> namespaces = value;
      case FEATURES + "namespace-prefixes" -> prefixes = value;
      default -> { if (value != getFeature(name)) throw new SAXNotSupportedException(name); }
    }
  }
  @Override public Object getProperty(String name) throws SAXNotRecognizedException {
    if (!LEXICAL.equals(name)) throw new SAXNotRecognizedException(name);
    return lexical;
  }
  @Override public void setProperty(String name, Object value) throws SAXNotRecognizedException, SAXNotSupportedException {
    if (!LEXICAL.equals(name)) throw new SAXNotRecognizedException(name);
    if (value != null && !(value instanceof LexicalHandler)) throw new SAXNotSupportedException(name);
    lexical = (LexicalHandler) value;
  }
  @Override public void setContentHandler(ContentHandler h) { content = h; }
  @Override public ContentHandler getContentHandler() { return content; }
  @Override public void setDTDHandler(DTDHandler h) { dtd = h; }
  @Override public DTDHandler getDTDHandler() { return dtd; }
  @Override public void setEntityResolver(EntityResolver h) { resolver = h; }
  @Override public EntityResolver getEntityResolver() { return resolver; }
  @Override public void setErrorHandler(ErrorHandler h) { errors = h; }
  @Override public ErrorHandler getErrorHandler() { return errors; }

  // GuestDocuments opens top-level addresses in the guest. Never let the host parser open one.
  @Override public void parse(String address) throws IOException { throw new IOException("No input stream for " + address); }

  @Override public void parse(InputSource in) throws IOException, SAXException {
    if (namespaces && prefixes) throw new SAXNotSupportedException("Cannot process both namespaces and namespace prefixes");
    InputSource streams = XmlInput.streams(in);
    XMLReader scanner;
    try {
      SAXParserFactory f = SAXParserFactory.newDefaultInstance();
      f.setNamespaceAware(namespaces);
      scanner = f.newSAXParser().getXMLReader();
    } catch (ParserConfigurationException e) { throw new SAXException(e); }
    scanner.setProperty("http://apache.org/xml/properties/locale", java.util.Locale.ROOT);
    scanner.setFeature("http://apache.org/xml/features/nonvalidating/load-external-dtd", false);
    scanner.setFeature(FEATURES + "external-parameter-entities", false);
    scanner.setProperty(XMLConstants.ACCESS_EXTERNAL_DTD, "");
    scanner.setFeature(FEATURES + "resolve-dtd-uris", false);
    // Only request callbacks if an app can supply replacement text. The resolver below always
    // returns a stream, including for an unanswered request or a bare system ID.
    scanner.setFeature(FEATURES + "external-general-entities", resolver != null);
    XmlPositions positions = XmlPositions.forInput(streams);
    Events events = new Events(positions, streams.getSystemId());
    scanner.setEntityResolver(events);
    scanner.setContentHandler(events);
    scanner.setDTDHandler(events);
    scanner.setErrorHandler(events);
    scanner.setProperty(LEXICAL, events);
    if (positions != null) {
      streams.setCharacterStream(positions);
      streams.setByteStream(null);
    }
    scanner.parse(streams);
  }

  private final class Events extends DefaultHandler2 {
    final XmlPositions positions;
    final LocatorImpl location = new LocatorImpl();
    Locator scanner;
    final ArrayDeque<String> mappings = new ArrayDeque<>();
    int entities;
    final String systemId;
    Events(XmlPositions positions, String systemId) { this.positions = positions; this.systemId = systemId; }

    @Override public void setDocumentLocator(Locator locator) {
      scanner = locator;
      location.setPublicId(locator.getPublicId());
      location.setSystemId(systemId);
      at(false, false);
      if (content != null) content.setDocumentLocator(location);
    }
    private void at(boolean tag, boolean end) {
      if (entities > 0) return;
      if (positions != null) positions.locate(scanner, location, tag, end);
      else {
        location.setLineNumber(scanner.getLineNumber());
        location.setColumnNumber(Math.max(0, scanner.getColumnNumber() - 1));
      }
    }
    @Override public void startDocument() throws SAXException { if (content != null) content.startDocument(); }
    @Override public void endDocument() throws SAXException {
      if (positions != null) positions.finish(location);
      if (content != null) content.endDocument();
    }
    @Override public void startElement(String uri, String local, String q, Attributes a) throws SAXException {
      at(true, false);
      if (content == null) return;
      AttributesView view = new AttributesView(a);
      try { content.startElement(uri, local, q, view); }
      finally { view.current = false; view.clear(); }
    }
    @Override public void endElement(String uri, String local, String q) throws SAXException {
      at(true, true);
      if (content != null) content.endElement(uri, local, q);
    }
    @Override public void characters(char[] c, int start, int length) throws SAXException {
      if (content != null) content.characters(c, start, length);
    }
    @Override public void ignorableWhitespace(char[] c, int start, int length) throws SAXException { characters(c, start, length); }
    @Override public void startPrefixMapping(String prefix, String uri) throws SAXException {
      at(true, false);
      mappings.push(prefix);
      if (content != null) content.startPrefixMapping(prefix, uri);
    }
    @Override public void endPrefixMapping(String prefix) throws SAXException {
      // Expat unwinds all declarations on the same element in reverse order.
      String ended = mappings.pop();
      if (content != null) content.endPrefixMapping(ended);
    }
    @Override public void processingInstruction(String target, String data) throws SAXException {
      at(true, false);
      if (content != null) content.processingInstruction(target, data);
    }
    @Override public void notationDecl(String name, String pub, String sys) throws SAXException {
      if (dtd != null) dtd.notationDecl(name, pub, sys);
    }
    @Override public void unparsedEntityDecl(String name, String pub, String sys, String notation) throws SAXException {
      if (dtd != null) dtd.unparsedEntityDecl(name, pub, sys, notation);
    }
    @Override public void startDTD(String name, String pub, String sys) throws SAXException {
      if (lexical != null) lexical.startDTD(name, pub, sys);
    }
    @Override public void endDTD() throws SAXException {
      at(false, false);
      if (lexical != null) lexical.endDTD();
    }
    @Override public void startCDATA() throws SAXException { if (lexical != null) lexical.startCDATA(); }
    @Override public void endCDATA() throws SAXException { if (lexical != null) lexical.endCDATA(); }
    @Override public void comment(char[] c, int start, int length) throws SAXException {
      at(true, false);
      if (lexical != null) lexical.comment(c, start, length);
    }
    @Override public void startEntity(String name) {
      if (entities++ == 0 && positions != null) positions.entity(location);
    }
    @Override public void endEntity(String name) { entities--; }

    @Override public InputSource resolveEntity(String name, String pub, String base, String sys) throws SAXException, IOException {
      if (resolver != null && sys != null) {
        // Xerces can synthesize a file: base from the JVM's working directory.
        if (systemId != null) {
          try { sys = java.net.URI.create(systemId).resolve(sys).toString(); } catch (IllegalArgumentException ignored) {}
        }
        InputSource answer = resolver.resolveEntity(pub, sys);
        if (answer != null) {
          // Snapshot the streams. An app's InputSource may override its accessors. Nothing
          // given to the scanner here can turn into an address-only source on a second read.
          Reader chars = answer.getCharacterStream();
          if (chars != null) return new InputSource(chars);
          InputStream bytes = answer.getByteStream();
          if (bytes != null) {
            InputSource supplied = new InputSource(bytes);
            supplied.setEncoding(answer.getEncoding());
            return supplied;
          }
        }
      }
      return new InputSource(new StringReader(""));
    }

    @Override public void fatalError(SAXParseException e) throws SAXException {
      // A malformed declaration can fail in version detection, before setDocumentLocator.
      if (scanner == null) {
        location.setLineNumber(Math.max(1, e.getLineNumber()));
        location.setColumnNumber(Math.max(0, e.getColumnNumber() - 1));
      } else at(false, false);
      String message = e.getMessage();
      // Xerces exposes diagnostic text through SAX. Use its root locale, preserve the
      // original exception as the cause, and pass through diagnostics without a known equivalent.
      if (message.startsWith("JAXP00010001:") || message.contains("jdk.xml.entityExpansionLimit") || message.contains("jdk.xml.totalEntitySizeLimit"))
        message = "limit on input amplification factor breached: " + message;
      else if (message.contains("must be terminated by the matching end-tag") || message.contains("must start and end within the same entity") && entities > 0)
        message = "mismatched tag";
      else if (message.startsWith("Premature end of file") || message.contains("must start and end within the same entity"))
        message = "no element found";
      else if (message.startsWith("Content is not allowed in prolog")) message = "syntax error";
      else if (message.startsWith("Content is not allowed in trailing section") || message.startsWith("The markup in the document following"))
        message = "junk after document element";
      else if (message.startsWith("An invalid XML character") || message.startsWith("The entity name must immediately follow"))
        message = "not well-formed (invalid token)";
      else if (message.contains("was referenced, but not declared")) {
        message = "undefined entity";
        if (positions != null) positions.reference(location);
      } else if (message.startsWith("The prefix ") && message.contains("is not bound")) {
        message = "unbound prefix";
        if (positions != null) positions.tag(location);
      } else if (message.startsWith("Attribute ") && message.contains("was already specified")) {
        message = "duplicate attribute";
        if (positions != null) positions.attribute(location);
      }
      throw new SAXParseException("At line " + location.getLineNumber() + ", column " + location.getColumnNumber() + ": " + message, location, e);
    }
  }

  /** Attributes belong to the startElement call. Xerces reuses its buffer for subsequent elements. */
  private static final class AttributesView extends AttributesImpl {
    boolean current = true;
    AttributesView(Attributes original) { super(original); }
    private void check() { if (!current) throw new IllegalStateException("Attributes are only valid in startElement"); }
    @Override public int getLength() { check(); return super.getLength(); }
    @Override public String getURI(int i) { check(); return super.getURI(i); }
    @Override public String getLocalName(int i) { check(); return super.getLocalName(i); }
    @Override public String getQName(int i) { check(); return super.getQName(i); }
    @Override public int getIndex(String name) { check(); return super.getIndex(Objects.requireNonNull(name)); }
    @Override public int getIndex(String uri, String local) {
      check();
      return super.getIndex(Objects.requireNonNull(uri), Objects.requireNonNull(local));
    }
    @Override public String getValue(int i) { check(); return super.getValue(i); }
    @Override public String getValue(String name) { return getValue(getIndex(name)); }
    @Override public String getValue(String uri, String local) { return getValue(getIndex(uri, local)); }
    @Override public String getType(int i) { return getQName(i) == null ? null : "CDATA"; }
    @Override public String getType(String name) { return getType(getIndex(name)); }
    @Override public String getType(String uri, String local) { return getType(getIndex(uri, local)); }
  }
}
