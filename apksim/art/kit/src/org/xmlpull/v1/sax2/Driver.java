package org.xmlpull.v1.sax2;

import java.io.IOException;
import org.xml.sax.Attributes;
import org.xml.sax.ContentHandler;
import org.xml.sax.DTDHandler;
import org.xml.sax.EntityResolver;
import org.xml.sax.ErrorHandler;
import org.xml.sax.InputSource;
import org.xml.sax.Locator;
import org.xml.sax.SAXException;
import org.xml.sax.SAXNotRecognizedException;
import org.xml.sax.SAXNotSupportedException;
import org.xml.sax.SAXParseException;
import org.xml.sax.XMLReader;
import org.xml.sax.helpers.DefaultHandler;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserException;
import org.xmlpull.v1.XmlPullParserFactory;

/** A SAX reader whose events come from a pull parser, which is also the locator and the attributes it reports. */
public class Driver implements Locator, XMLReader, Attributes {
  protected static final String DECLARATION_HANDLER_PROPERTY = "http://xml.org/sax/properties/declaration-handler";
  protected static final String LEXICAL_HANDLER_PROPERTY = "http://xml.org/sax/properties/lexical-handler";
  protected static final String NAMESPACES_FEATURE = "http://xml.org/sax/features/namespaces";
  protected static final String NAMESPACE_PREFIXES_FEATURE = "http://xml.org/sax/features/namespace-prefixes";
  protected static final String VALIDATION_FEATURE = "http://xml.org/sax/features/validation";
  protected static final String APACHE_SCHEMA_VALIDATION_FEATURE = "http://apache.org/xml/features/validation/schema";
  protected static final String APACHE_DYNAMIC_VALIDATION_FEATURE = "http://apache.org/xml/features/validation/dynamic";

  protected ContentHandler contentHandler = new DefaultHandler();
  protected ErrorHandler errorHandler = new DefaultHandler();
  protected String systemId;
  protected XmlPullParser pp;

  public Driver() throws XmlPullParserException {
    XmlPullParserFactory factory = XmlPullParserFactory.newInstance();
    factory.setNamespaceAware(true);
    pp = factory.newPullParser();
  }
  public Driver(XmlPullParser pp) throws XmlPullParserException { this.pp = pp; }

  public int getLength() { return pp.getAttributeCount(); }
  public String getURI(int index) { return pp.getAttributeNamespace(index); }
  public String getLocalName(int index) { return pp.getAttributeName(index); }
  public String getQName(int index) { return name(pp.getAttributePrefix(index), pp.getAttributeName(index)); }
  public String getType(int index) { return pp.getAttributeType(index); }
  public String getValue(int index) { return pp.getAttributeValue(index); }
  public int getIndex(String uri, String localName) {
    for (int i = 0; i < getLength(); i++) if (getURI(i).equals(uri) && getLocalName(i).equals(localName)) return i;
    return -1;
  }
  public int getIndex(String qName) {
    for (int i = 0; i < getLength(); i++) if (getQName(i).equals(qName)) return i;
    return -1;
  }
  public String getType(String uri, String localName) { return typeAt(getIndex(uri, localName)); }
  public String getType(String qName) { return typeAt(getIndex(qName)); }
  public String getValue(String uri, String localName) { return pp.getAttributeValue(uri, localName); }
  public String getValue(String qName) { int i = getIndex(qName); return i < 0 ? null : getValue(i); }
  private String typeAt(int index) { return index < 0 ? null : getType(index); }
  private static String name(String prefix, String local) { return prefix == null || prefix.isEmpty() ? local : prefix + ":" + local; }

  public String getPublicId() { return null; }
  public String getSystemId() { return systemId; }
  public int getLineNumber() { return pp.getLineNumber(); }
  public int getColumnNumber() { return pp.getColumnNumber(); }

  public boolean getFeature(String name) throws SAXNotRecognizedException, SAXNotSupportedException {
    if (NAMESPACES_FEATURE.equals(name)) return pp.getFeature(XmlPullParser.FEATURE_PROCESS_NAMESPACES);
    if (NAMESPACE_PREFIXES_FEATURE.equals(name)) return pp.getFeature(XmlPullParser.FEATURE_REPORT_NAMESPACE_ATTRIBUTES);
    if (VALIDATION_FEATURE.equals(name)) return pp.getFeature(XmlPullParser.FEATURE_VALIDATION);
    return pp.getFeature(name);
  }
  public void setFeature(String name, boolean value) throws SAXNotRecognizedException, SAXNotSupportedException {
    try {
      if (NAMESPACES_FEATURE.equals(name)) pp.setFeature(XmlPullParser.FEATURE_PROCESS_NAMESPACES, value);
      else if (NAMESPACE_PREFIXES_FEATURE.equals(name)) {
        if (pp.getFeature(XmlPullParser.FEATURE_REPORT_NAMESPACE_ATTRIBUTES) != value) pp.setFeature(XmlPullParser.FEATURE_REPORT_NAMESPACE_ATTRIBUTES, value);
      } else if (VALIDATION_FEATURE.equals(name)) pp.setFeature(XmlPullParser.FEATURE_VALIDATION, value);
      else pp.setFeature(name, value);
    } catch (XmlPullParserException e) {
      throw new SAXNotSupportedException("problem with setting feature " + name + ": " + e);
    }
  }
  public Object getProperty(String name) throws SAXNotRecognizedException, SAXNotSupportedException {
    if (DECLARATION_HANDLER_PROPERTY.equals(name) || LEXICAL_HANDLER_PROPERTY.equals(name)) return null;
    return pp.getProperty(name);
  }
  public void setProperty(String name, Object value) throws SAXNotRecognizedException, SAXNotSupportedException {
    if (DECLARATION_HANDLER_PROPERTY.equals(name) || LEXICAL_HANDLER_PROPERTY.equals(name)) throw new SAXNotSupportedException("not supported setting property " + name);
    try { pp.setProperty(name, value); } catch (XmlPullParserException e) { throw new SAXNotSupportedException("not supported set property " + name + ": " + e); }
  }
  public void setEntityResolver(EntityResolver resolver) {} // a pull parser resolves no external entities, which the class documents
  public EntityResolver getEntityResolver() { return null; }
  public void setDTDHandler(DTDHandler handler) {} // nor does it report a DTD's declarations
  public DTDHandler getDTDHandler() { return null; }
  public void setContentHandler(ContentHandler handler) { contentHandler = handler; }
  public ContentHandler getContentHandler() { return contentHandler; }
  public void setErrorHandler(ErrorHandler handler) { errorHandler = handler; }
  public ErrorHandler getErrorHandler() { return errorHandler; }

  public void parse(String systemId) throws SAXException, IOException { parse(new InputSource(systemId)); }
  public void parse(InputSource source) throws SAXException, IOException {
    systemId = source.getSystemId();
    contentHandler.setDocumentLocator(this);
    try {
      if (source.getCharacterStream() != null) pp.setInput(source.getCharacterStream());
      else if (source.getByteStream() != null) pp.setInput(source.getByteStream(), source.getEncoding());
      else if (systemId != null) {
        try { pp.setInput(new java.io.FileInputStream(systemId), null); }
        catch (java.io.FileNotFoundException e) { fatal(new SAXParseException("could not open file with systemId " + systemId, this, e)); return; }
      } else { fatal(new SAXParseException("null source systemId", this)); return; }
    } catch (XmlPullParserException e) {
      fatal(new SAXParseException("parsing initialization error: " + e, this, e));
      return;
    }
    try {
      contentHandler.startDocument();
      pp.next(); // the document's start
      if (pp.getEventType() != XmlPullParser.START_TAG) {
        fatal(new SAXParseException("expected start tag not" + pp.getPositionDescription(), this));
        return;
      }
    } catch (XmlPullParserException e) {
      fatal(new SAXParseException("parsing initialization error: " + e, this, e));
      return;
    }
    parseSubTree(pp);
    contentHandler.endDocument();
  }
  private void fatal(SAXParseException e) throws SAXException { errorHandler.fatalError(e); }

  /** The element the parser stands at, with all that is in it. */
  public void parseSubTree(XmlPullParser parser) throws SAXException, IOException {
    pp = parser;
    // A phone's reader tells every mapping in force at each element, and names an element's end by its local name or, without
    // a prefix, by the last prefixed name it began. Handlers go by the local name, but what they are given is the same here.
    String prefixed = "";
    boolean aware = pp.getFeature(XmlPullParser.FEATURE_PROCESS_NAMESPACES);
    try {
      if (pp.getEventType() != XmlPullParser.START_TAG) throw new SAXException("start tag must be read before skiping subtree" + pp.getPositionDescription());
      int level = pp.getDepth() - 1, type = XmlPullParser.START_TAG;
      do {
        switch (type) {
          case XmlPullParser.START_TAG:
            if (aware) {
              for (int i = 0; i < pp.getNamespaceCount(pp.getDepth()); i++) contentHandler.startPrefixMapping(prefix(i), pp.getNamespaceUri(i));
              if (pp.getPrefix() != null) prefixed = name(pp.getPrefix(), pp.getName());
              startElement(pp.getNamespace(), pp.getName(), pp.getPrefix() == null ? pp.getName() : prefixed);
            } else startElement(pp.getNamespace(), pp.getName(), pp.getName());
            break;
          case XmlPullParser.TEXT:
            int[] at = new int[2];
            char[] text = pp.getTextCharacters(at);
            contentHandler.characters(text, at[0], at[1]);
            break;
          case XmlPullParser.END_TAG:
            contentHandler.endElement(pp.getNamespace(), pp.getName(), aware && pp.getPrefix() == null ? prefixed : pp.getName());
            if (aware) for (int i = pp.getNamespaceCount(pp.getDepth() - 1) - 1; i >= 0; i--) contentHandler.endPrefixMapping(prefix(i));
            break;
          case XmlPullParser.END_DOCUMENT:
            return;
          default:
        }
        type = pp.next();
      } while (pp.getDepth() > level);
    } catch (XmlPullParserException e) {
      SAXParseException said = new SAXParseException("parsing error: " + e, this, e);
      errorHandler.fatalError(said);
    }
  }
  private String prefix(int i) throws XmlPullParserException { String p = pp.getNamespacePrefix(i); return p == null ? "" : p; }

  protected void startElement(String namespace, String localName, String qName) throws SAXException { contentHandler.startElement(namespace, localName, qName, this); }
}
