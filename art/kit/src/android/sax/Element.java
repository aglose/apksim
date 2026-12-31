package android.sax;

import java.util.HashMap;
import java.util.Map;
import org.xml.sax.Locator;
import org.xml.sax.SAXParseException;

/** One element that an app wants to hear about, with the children it named. */
public class Element {
  final String uri, localName;
  final int depth;
  final Element parent;
  Map<String, Element> children;
  private Map<Element, Boolean> required; // whether each was seen in the element that is open
  StartElementListener startElementListener;
  EndElementListener endElementListener;
  EndTextElementListener endTextElementListener;

  Element(Element parent, String uri, String localName, int depth) {
    this.parent = parent;
    this.uri = uri;
    this.localName = localName;
    this.depth = depth;
  }

  private static String key(String uri, String localName) { return uri + '\n' + localName; }

  public Element getChild(String localName) { return getChild("", localName); }

  public Element getChild(String uri, String localName) {
    if (endTextElementListener != null) throw new IllegalStateException("This element already has an end text element listener. It cannot have children.");
    if (children == null) children = new HashMap<>();
    return children.computeIfAbsent(key(uri, localName), k -> new Element(this, uri, localName, depth + 1));
  }

  public Element requireChild(String localName) { return requireChild("", localName); }

  public Element requireChild(String uri, String localName) {
    Element child = getChild(uri, localName);
    if (required == null) required = new HashMap<>();
    required.put(child, false);
    return child;
  }

  public void setElementListener(ElementListener listener) {
    setStartElementListener(listener);
    setEndElementListener(listener);
  }

  public void setTextElementListener(TextElementListener listener) {
    setStartElementListener(listener);
    setEndTextElementListener(listener);
  }

  public void setStartElementListener(StartElementListener listener) {
    if (startElementListener != null) throw new IllegalStateException("Start element listener has already been set.");
    startElementListener = listener;
  }

  public void setEndElementListener(EndElementListener listener) {
    if (endElementListener != null) throw new IllegalStateException("End element listener has already been set.");
    endElementListener = listener;
  }

  public void setEndTextElementListener(EndTextElementListener listener) {
    if (endTextElementListener != null) throw new IllegalStateException("End text element listener has already been set.");
    if (children != null) throw new IllegalStateException("This element already has children. It cannot have an end text element listener.");
    endTextElementListener = listener;
  }

  Element find(String uri, String localName) { return children == null ? null : children.get(key(uri, localName)); }

  /** The element opens: none of what it requires was seen. */
  void open() {
    if (required != null) for (Map.Entry<Element, Boolean> e : required.entrySet()) e.setValue(false);
    if (parent != null && parent.required != null && parent.required.containsKey(this)) parent.required.put(this, true);
  }

  void check(Locator locator) throws SAXParseException {
    if (required != null) for (Map.Entry<Element, Boolean> e : required.entrySet())
      if (!e.getValue()) throw new BadXmlException("Element named " + this + " is missing required child element named " + e.getKey() + ".", locator);
  }

  @Override public String toString() { return uri.isEmpty() ? "'" + localName + "'" : "'" + uri + ":" + localName + "'"; }

  static final class BadXmlException extends SAXParseException {
    BadXmlException(String message, Locator locator) { super(message, locator); }
    @Override public String getMessage() { return "Line " + getLineNumber() + ": " + super.getMessage(); }
  }
}
