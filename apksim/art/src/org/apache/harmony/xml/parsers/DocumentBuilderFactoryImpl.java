package org.apache.harmony.xml.parsers;

import java.io.IOException;
import javax.xml.XMLConstants;
import javax.xml.parsers.*;
import org.apache.harmony.xml.XmlInput;
import org.apache.harmony.xml.dom.DocumentImpl;
import org.w3c.dom.*;
import org.xml.sax.*;

/** Only the two standard SAX features reach Android's DOM factory. Never pass arbitrary app settings to Xerces. */
public final class DocumentBuilderFactoryImpl extends DocumentBuilderFactory {
  private final boolean android;
  public DocumentBuilderFactoryImpl() { this(true); }
  public DocumentBuilderFactoryImpl(boolean android) { this.android = android; }

  private static final String NS = "http://xml.org/sax/features/namespaces", VALIDATE = "http://xml.org/sax/features/validation";

  @Override public void setFeature(String name, boolean value) throws ParserConfigurationException {
    switch (name) {
      case NS -> setNamespaceAware(value);
      case VALIDATE -> setValidating(value);
      default -> throw new ParserConfigurationException(name);
    }
  }
  @Override public boolean getFeature(String name) throws ParserConfigurationException {
    return switch (name) {
      case NS -> isNamespaceAware();
      case VALIDATE -> isValidating();
      default -> throw new ParserConfigurationException(name);
    };
  }
  @Override public void setAttribute(String name, Object value) { throw new IllegalArgumentException(name); }
  @Override public Object getAttribute(String name) { throw new IllegalArgumentException(name); }

  @Override public DocumentBuilder newDocumentBuilder() throws ParserConfigurationException {
    if (isValidating()) throw new ParserConfigurationException("No validating DocumentBuilder implementation available");
    DocumentBuilderFactory f = DocumentBuilderFactory.newDefaultInstance();
    f.setFeature("http://xml.org/sax/features/external-general-entities", false);
    f.setFeature("http://xml.org/sax/features/external-parameter-entities", false);
    f.setFeature("http://apache.org/xml/features/nonvalidating/load-external-dtd", false);
    f.setAttribute(XMLConstants.ACCESS_EXTERNAL_DTD, "");
    f.setNamespaceAware(isNamespaceAware());
    f.setCoalescing(isCoalescing());
    f.setIgnoringComments(isIgnoringComments());
    f.setIgnoringElementContentWhitespace(isIgnoringElementContentWhitespace());
    // Android preserves a reference with no children, even for an internal entity.
    f.setExpandEntityReferences(false);
    return new Builder(f.newDocumentBuilder(), android);
  }

  private static final class Builder extends DocumentBuilder {
    private final DocumentBuilder delegate;
    private final boolean android;
    Builder(DocumentBuilder delegate, boolean android) { this.delegate = delegate; this.android = android; }
    private Document document(Document tree) { return android ? new DocumentImpl(tree) : tree; }

    @Override public Document parse(InputSource in) throws SAXException, IOException {
      return document(delegate.parse(XmlInput.streams(in)));
    }
    @Override public Document newDocument() { return document(delegate.newDocument()); }
    @Override public DOMImplementation getDOMImplementation() { return delegate.getDOMImplementation(); }
    @Override public boolean isNamespaceAware() { return delegate.isNamespaceAware(); }
    @Override public boolean isValidating() { return false; }
    @Override public void reset() { delegate.reset(); }
    @Override public void setErrorHandler(ErrorHandler handler) { delegate.setErrorHandler(handler); }
    @Override public void setEntityResolver(EntityResolver resolver) { delegate.setEntityResolver(resolver); }
  }
}
