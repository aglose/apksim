package android.util;

import com.android.org.kxml2.io.KXmlParser;
import com.android.org.kxml2.io.KXmlSerializer;
import java.io.IOException;
import java.io.InputStream;
import java.io.Reader;
import java.io.StringReader;
import java.io.UnsupportedEncodingException;
import javax.xml.parsers.ParserConfigurationException;
import javax.xml.parsers.SAXParserFactory;
import org.xml.sax.ContentHandler;
import org.xml.sax.InputSource;
import org.xml.sax.SAXException;
import org.xml.sax.XMLReader;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserException;
import org.xmlpull.v1.XmlSerializer;

public class Xml {
  public static String FEATURE_RELAXED = "http://xmlpull.org/v1/doc/features.html#relaxed";

  private Xml() {}

  public enum Encoding {
    US_ASCII("US-ASCII"), UTF_8("UTF-8"), UTF_16("UTF-16"), ISO_8859_1("ISO-8859-1");
    final String expatName;
    Encoding(String name) { expatName = name; }
  }

  public static void parse(String xml, ContentHandler handler) throws SAXException {
    try { parse(new StringReader(xml), handler); } catch (IOException e) { throw new AssertionError(e); }
  }
  public static void parse(Reader in, ContentHandler handler) throws IOException, SAXException { parse(new InputSource(in), handler); }
  public static void parse(InputStream in, Encoding encoding, ContentHandler handler) throws IOException, SAXException {
    InputSource source = new InputSource(in);
    source.setEncoding(encoding.expatName);
    parse(source, handler);
  }
  private static void parse(InputSource source, ContentHandler handler) throws IOException, SAXException {
    try {
      SAXParserFactory factory = SAXParserFactory.newInstance();
      factory.setNamespaceAware(true);
      XMLReader reader = factory.newSAXParser().getXMLReader();
      reader.setContentHandler(handler);
      reader.parse(source);
    } catch (ParserConfigurationException e) { throw new SAXException(e); }
  }

  public static XmlPullParser newPullParser() {
    KXmlParser parser = new KXmlParser();
    try { parser.setFeature(XmlPullParser.FEATURE_PROCESS_NAMESPACES, true); } catch (XmlPullParserException e) { throw new AssertionError(e); }
    return parser;
  }
  public static XmlSerializer newSerializer() { return new KXmlSerializer(); }

  public static Encoding findEncodingByName(String name) throws UnsupportedEncodingException {
    if (name == null) return Encoding.UTF_8;
    for (Encoding e : Encoding.values()) if (e.expatName.equalsIgnoreCase(name)) return e;
    throw new UnsupportedEncodingException(name);
  }

  public static AttributeSet asAttributeSet(XmlPullParser parser) {
    return parser instanceof AttributeSet ? (AttributeSet) parser : new XmlPullAttributes(parser);
  }
}
