package android.net.wifi.hotspot2.omadm;

import java.io.IOException;
import org.xml.sax.Attributes;
import org.xml.sax.SAXException;
import org.xml.sax.helpers.DefaultHandler;

/** The OMA-DM reader builds the Passpoint tree with the framework's ordinary SAX reader. */
public class XMLParser extends DefaultHandler {
  private XMLNode root, current;

  public XMLNode parse(String xml) throws IOException, SAXException {
    if (xml == null || xml.isEmpty()) throw new IOException("XML string not provided");
    root = current = null;
    android.util.Xml.parse(xml, this);
    return root;
  }

  @Override public void startElement(String uri, String local, String name, Attributes attributes) throws SAXException {
    XMLNode next = new XMLNode(current, name);
    if (current != null) current.addChild(next);
    else if (root == null) root = next;
    else throw new SAXException("More than one root node");
    current = next;
  }

  @Override public void characters(char[] chars, int start, int length) {
    if (current != null) current.addText(new String(chars, start, length));
  }

  @Override public void endElement(String uri, String local, String name) throws SAXException {
    if (current == null || !name.equals(current.getTag())) throw new SAXException("Unexpected end tag " + name);
    current.close();
    current = current.getParent();
  }
}
