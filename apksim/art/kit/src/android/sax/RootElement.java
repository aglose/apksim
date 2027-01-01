package android.sax;

import org.xml.sax.Attributes;
import org.xml.sax.ContentHandler;
import org.xml.sax.Locator;
import org.xml.sax.SAXException;
import org.xml.sax.helpers.DefaultHandler;

/** The document's own element, whose handler tells the listeners below it what a parser reads. */
public class RootElement extends Element {
  private final Handler handler = new Handler();

  public RootElement(String uri, String localName) { super(null, uri, localName, 0); }
  public RootElement(String localName) { this("", localName); }

  public ContentHandler getContentHandler() { return handler; }

  private final class Handler extends DefaultHandler {
    private Locator locator;
    private int depth = -1;
    private Element current; // the innermost open element that the app named
    private StringBuilder body;

    @Override public void setDocumentLocator(Locator locator) { this.locator = locator; }

    @Override public void startElement(String uri, String localName, String qName, Attributes attributes) throws SAXException {
      int at = ++depth;
      if (at == 0) {
        if (!RootElement.this.uri.equals(uri) || !RootElement.this.localName.equals(localName))
          throw new BadXmlException("Root element name does not match. Expected: " + RootElement.this + ", Got: "
              + new Element(null, uri, localName, 0), locator);
        start(RootElement.this, attributes);
        return;
      }
      if (body != null) throw new BadXmlException("Encountered mixed content within text element named " + current + ".", locator);
      if (at == current.depth + 1) {
        Element child = current.find(uri, localName);
        if (child != null) start(child, attributes);
      }
    }

    private void start(Element e, Attributes attributes) {
      current = e;
      e.open();
      if (e.startElementListener != null) e.startElementListener.start(attributes);
      if (e.endTextElementListener != null) body = new StringBuilder();
    }

    @Override public void characters(char[] buffer, int start, int length) {
      if (body != null) body.append(buffer, start, length);
    }

    @Override public void endElement(String uri, String localName, String qName) throws SAXException {
      if (depth == current.depth) {
        Element e = current;
        e.check(locator);
        if (e.endElementListener != null) e.endElementListener.end();
        if (body != null) {
          String text = body.toString();
          body = null;
          e.endTextElementListener.end(text);
        }
        current = e.parent;
      }
      depth--;
    }
  }
}
