package fixture;

import static fixture.Check.*;

import android.content.Context;
import android.util.Xml;
import java.io.*;
import javax.xml.parsers.*;
import javax.xml.transform.*;
import javax.xml.transform.dom.DOMSource;
import javax.xml.transform.stream.StreamResult;
import javax.xml.xpath.*;
import org.w3c.dom.*;
import org.xml.sax.*;
import org.xml.sax.helpers.DefaultHandler;
import org.xmlpull.v1.*;

/** XML through the pull parser, its serializer, SAX, DOM, XPath and Transformer. */
public final class Markup {
  private static final String TEXT = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<a:list xmlns:a=\"urn:a\" n=\"2\"><!-- c --><item id='1'>one &amp; &#x41;</item>"
      + "<item id='2'><![CDATA[<two>]]></item><empty/></a:list>";

  public static void run(Context context) throws Throwable {
    pull();
    serial();
    trees();
  }

  private static void pull() throws Exception {
    XmlPullParser p = Xml.newPullParser();
    p.setInput(new ByteArrayInputStream(TEXT.getBytes("UTF-8")), null);
    same("UTF-8", p.getInputEncoding());
    same(XmlPullParser.START_DOCUMENT, p.getEventType());
    same(XmlPullParser.START_TAG, p.next());
    p.require(XmlPullParser.START_TAG, "urn:a", "list");
    same("a", p.getPrefix());
    same(1, p.getDepth());
    same(1, p.getNamespaceCount(1));
    same("urn:a", p.getNamespaceUri(0));
    same("a", p.getNamespacePrefix(0));
    same("urn:a", p.getNamespace("a"));
    same("2", p.getAttributeValue(null, "n"));
    same(null, p.getAttributePrefix(0));
    same("CDATA", p.getAttributeType(0));
    same(XmlPullParser.START_TAG, p.nextTag());
    same("1", p.getAttributeValue("", "id"));
    same("one & A", p.nextText());
    same(XmlPullParser.END_TAG, p.getEventType());
    p.nextTag();
    same(XmlPullParser.TEXT, p.next());
    int[] range = new int[2];
    char[] chars = p.getTextCharacters(range);
    same("<two>", new String(chars, range[0], range[1]));
    check(!p.isWhitespace());
    p.next();
    p.nextTag();
    check(p.isEmptyElementTag());
    p.next();
    same("empty", p.getName());
    p.next();
    p.next();
    same(XmlPullParser.END_DOCUMENT, p.getEventType());
    fails(XmlPullParserException.class, () -> p.require(XmlPullParser.START_TAG, null, "x"));

    XmlPullParserFactory factory = XmlPullParserFactory.newInstance();
    factory.setNamespaceAware(false);
    XmlPullParser raw = factory.newPullParser();
    raw.setInput(new StringReader(TEXT));
    raw.next();
    same("a:list", raw.getName());
    same(2, raw.getAttributeCount());
    while (raw.nextToken() != XmlPullParser.COMMENT) {}
    same(" c ", raw.getText());

    XmlPullParser bad = Xml.newPullParser();
    bad.setInput(new StringReader("<a><b></a>"));
    XmlPullParserException e = fails(XmlPullParserException.class, () -> { while (bad.next() != XmlPullParser.END_DOCUMENT) {} });
    same(1, e.getLineNumber());
  }

  private static void serial() throws Exception {
    XmlSerializer s = Xml.newSerializer();
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    s.setOutput(out, "utf-8");
    s.startDocument("utf-8", true);
    s.setPrefix("p", "urn:p");
    s.startTag("urn:p", "map").attribute(null, "k", "a\"<&\u00e9");
    s.startTag(null, "s").text("x<y>&\u20ac").endTag(null, "s");
    s.startTag(null, "none").endTag(null, "none");
    s.comment("c");
    s.cdsect("<raw>");
    s.entityRef("amp");
    same("map", s.getName());
    same(1, s.getDepth());
    s.endTag("urn:p", "map");
    s.endDocument();
    String text = out.toString("UTF-8");
    check(text.startsWith("<?xml version='1.0' encoding='utf-8' standalone='yes' ?><p:map k='a\"&lt;&amp;\u00e9' xmlns:p=\"urn:p\">"), text);
    check(text.endsWith("<s>x&lt;y&gt;&amp;\u20ac</s><none /><!--c--><![CDATA[<raw>]]>&amp;</p:map>"), text);

    XmlSerializer fast = Xml.newSerializer();
    fast.setFeature("http://xmlpull.org/v1/doc/features.html#indent-output", true);
    StringWriter w = new StringWriter();
    fast.setOutput(w);
    fast.startTag(null, "a").startTag(null, "b").endTag(null, "b").endTag(null, "a");
    fast.flush();
    check(w.toString().trim().matches("<a>\\s+<b />\\s+</a>"), w.toString());
    fails(IllegalArgumentException.class, () -> fast.endTag(null, "zz"));
  }

  private static void check(boolean ok) { yes(ok, "a check failed"); }
  private static void check(boolean ok, String what) { yes(ok, what); }

  private static void trees() throws Exception {
    StringBuilder seen = new StringBuilder();
    DefaultHandler handler = new DefaultHandler() {
      @Override public void startElement(String uri, String local, String name, Attributes a) { seen.append('<').append(local).append(a.getLength()).append(a.getValue("id")).append(uri); }
      @Override public void characters(char[] c, int from, int n) { seen.append(c, from, n); }
      @Override public void endElement(String uri, String local, String name) { seen.append('>'); }
      @Override public void fatalError(SAXParseException e) throws SAXException { throw e; }
    };
    Xml.parse(TEXT, handler);
    same("<list1nullurn:a<item11one & A><item12<two>><empty0null>>", seen.toString());
    seen.setLength(0);
    SAXParserFactory.newInstance().newSAXParser().parse(new ByteArrayInputStream("<r><q id='7'/></r>".getBytes()), handler);
    check(seen.toString().contains("7"), seen.toString());
    XMLReader reader = SAXParserFactory.newInstance().newSAXParser().getXMLReader();
    reader.setContentHandler(handler);
    SAXParseException broken = fails(SAXParseException.class, () -> reader.parse(new InputSource(new StringReader("<a>"))));
    same(1, broken.getLineNumber());

    DocumentBuilderFactory f = DocumentBuilderFactory.newInstance();
    f.setNamespaceAware(true);
    Document d = f.newDocumentBuilder().parse(new InputSource(new StringReader(TEXT)));
    Element root = d.getDocumentElement();
    same("list", root.getLocalName());
    NodeList items = root.getElementsByTagName("item");
    same(2, items.getLength());
    same("one & A", items.item(0).getTextContent());
    same("2", ((Element) items.item(1)).getAttribute("id"));
    same("one & A", XPathFactory.newInstance().newXPath().evaluate("//item[@id='1']", d));
    same(2.0, XPathFactory.newInstance().newXPath().evaluate("count(//item)", d, XPathConstants.NUMBER));
    Element made = d.createElement("made");
    made.setAttribute("x", "1");
    root.appendChild(made);
    Transformer t = TransformerFactory.newInstance().newTransformer();
    t.setOutputProperty(OutputKeys.OMIT_XML_DECLARATION, "yes");
    StringWriter w = new StringWriter();
    t.transform(new DOMSource(made), new StreamResult(w));
    same("<made x=\"1\"/>", w.toString());
  }
}
