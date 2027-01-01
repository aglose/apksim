package org.xmlpull.v1;

import com.android.org.kxml2.io.KXmlParser;
import com.android.org.kxml2.io.KXmlSerializer;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Map;

public class XmlPullParserFactory {
  public static final String PROPERTY_NAME = "org.xmlpull.v1.XmlPullParserFactory";
  protected ArrayList parserClasses, serializerClasses;
  protected String classNamesLocation;
  protected HashMap<String, Boolean> features = new HashMap<>();

  protected XmlPullParserFactory() {
    parserClasses = new ArrayList<>();
    serializerClasses = new ArrayList<>();
    parserClasses.add(KXmlParser.class);
    serializerClasses.add(KXmlSerializer.class);
  }

  public static XmlPullParserFactory newInstance() throws XmlPullParserException { return new XmlPullParserFactory(); }
  public static XmlPullParserFactory newInstance(String classNames, Class context) throws XmlPullParserException { return newInstance(); }

  public void setFeature(String name, boolean state) throws XmlPullParserException { features.put(name, state); }
  public boolean getFeature(String name) { return Boolean.TRUE.equals(features.get(name)); }
  public void setNamespaceAware(boolean aware) { features.put(XmlPullParser.FEATURE_PROCESS_NAMESPACES, aware); }
  public boolean isNamespaceAware() { return getFeature(XmlPullParser.FEATURE_PROCESS_NAMESPACES); }
  public void setValidating(boolean validating) { features.put(XmlPullParser.FEATURE_VALIDATION, validating); }
  public boolean isValidating() { return getFeature(XmlPullParser.FEATURE_VALIDATION); }

  public XmlPullParser newPullParser() throws XmlPullParserException {
    KXmlParser parser = new KXmlParser();
    for (Map.Entry<String, Boolean> e : features.entrySet()) if (e.getValue()) parser.setFeature(e.getKey(), true);
    return parser;
  }
  public XmlSerializer newSerializer() throws XmlPullParserException { return new KXmlSerializer(); }
}
