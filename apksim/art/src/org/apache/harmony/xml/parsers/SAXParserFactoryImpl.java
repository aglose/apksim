package org.apache.harmony.xml.parsers;

import java.util.*;
import javax.xml.parsers.*;
import org.apache.harmony.xml.ExpatReader;
import org.xml.sax.*;
import org.xml.sax.helpers.XMLReaderAdapter;

/** Android's factory records SAX features. Only the reader knows which of them it can honour. */
public final class SAXParserFactoryImpl extends SAXParserFactory {
  private static final String FEATURES = "http://xml.org/sax/features/";
  private final Map<String, Boolean> features = new HashMap<>();

  @Override public void setNamespaceAware(boolean value) { features.put(FEATURES + "namespaces", value); }
  @Override public boolean isNamespaceAware() { return features.getOrDefault(FEATURES + "namespaces", false); }
  @Override public void setValidating(boolean value) { features.put(FEATURES + "validation", value); }
  @Override public boolean isValidating() { return features.getOrDefault(FEATURES + "validation", false); }

  @Override public void setFeature(String name, boolean value) throws SAXNotRecognizedException {
    if (!name.startsWith(FEATURES)) throw new SAXNotRecognizedException(name);
    features.put(name, value);
  }

  @Override public boolean getFeature(String name) throws SAXNotRecognizedException {
    if (!name.startsWith(FEATURES)) throw new SAXNotRecognizedException(name);
    return features.getOrDefault(name, false);
  }

  @Override public SAXParser newSAXParser() throws ParserConfigurationException {
    try { return new Sax(Map.copyOf(features)); }
    catch (SAXException e) { throw new ParserConfigurationException(e.getMessage()); }
  }

  private static final class Sax extends SAXParser {
    private final Map<String, Boolean> initial;
    private ExpatReader reader;

    Sax(Map<String, Boolean> initial) throws SAXException {
      this.initial = initial;
      init();
    }
    private void init() throws SAXException {
      reader = new ExpatReader();
      for (var feature : initial.entrySet()) reader.setFeature(feature.getKey(), feature.getValue());
    }
    @Override public void reset() {
      try { init(); } catch (SAXException impossible) { throw new AssertionError(impossible); }
    }
    @Override public XMLReader getXMLReader() { return reader; }
    @Override public Parser getParser() throws SAXException { return new XMLReaderAdapter(reader); }
    @Override public boolean isNamespaceAware() {
      try { return reader.getFeature(FEATURES + "namespaces"); } catch (SAXException impossible) { throw new AssertionError(impossible); }
    }
    @Override public boolean isValidating() { return false; }
    @Override public Object getProperty(String name) throws SAXNotRecognizedException { return reader.getProperty(name); }
    @Override public void setProperty(String name, Object value) throws SAXNotRecognizedException, SAXNotSupportedException {
      reader.setProperty(name, value);
    }
  }
}
