package android.util;

import org.xmlpull.v1.XmlPullParser;

/** The attributes of the element that a parser of plain text XML is at. Values are text, never resources. */
class XmlPullAttributes implements AttributeSet {
  private final XmlPullParser parser;
  XmlPullAttributes(XmlPullParser parser) { this.parser = parser; }

  @Override public int getAttributeCount() { return parser.getAttributeCount(); }
  @Override public String getAttributeNamespace(int index) { return parser.getAttributeNamespace(index); }
  @Override public String getAttributeName(int index) { return parser.getAttributeName(index); }
  @Override public String getAttributeValue(int index) { return parser.getAttributeValue(index); }
  @Override public String getAttributeValue(String namespace, String name) { return parser.getAttributeValue(namespace, name); }
  @Override public String getPositionDescription() { return parser.getPositionDescription(); }
  @Override public int getAttributeNameResource(int index) { return 0; }

  @Override public int getAttributeListValue(String namespace, String name, String[] options, int none) { return list(getAttributeValue(namespace, name), options, none); }
  @Override public int getAttributeListValue(int index, String[] options, int none) { return list(getAttributeValue(index), options, none); }
  @Override public boolean getAttributeBooleanValue(String namespace, String name, boolean none) { return bool(getAttributeValue(namespace, name), none); }
  @Override public boolean getAttributeBooleanValue(int index, boolean none) { return bool(getAttributeValue(index), none); }
  @Override public int getAttributeResourceValue(String namespace, String name, int none) { return number(getAttributeValue(namespace, name), none); }
  @Override public int getAttributeResourceValue(int index, int none) { return number(getAttributeValue(index), none); }
  @Override public int getAttributeIntValue(String namespace, String name, int none) { return number(getAttributeValue(namespace, name), none); }
  @Override public int getAttributeIntValue(int index, int none) { return number(getAttributeValue(index), none); }
  @Override public int getAttributeUnsignedIntValue(String namespace, String name, int none) { return unsigned(getAttributeValue(namespace, name), none); }
  @Override public int getAttributeUnsignedIntValue(int index, int none) { return unsigned(getAttributeValue(index), none); }
  @Override public float getAttributeFloatValue(String namespace, String name, float none) { return real(getAttributeValue(namespace, name), none); }
  @Override public float getAttributeFloatValue(int index, float none) { return real(getAttributeValue(index), none); }

  @Override public String getIdAttribute() { return getAttributeValue(null, "id"); }
  @Override public String getClassAttribute() { return getAttributeValue(null, "class"); }
  @Override public int getIdAttributeResourceValue(int none) { return getAttributeResourceValue(null, "id", none); }
  @Override public int getStyleAttribute() { return getAttributeResourceValue(null, "style", 0); }

  private static int list(String value, String[] options, int none) {
    if (value != null) for (int i = 0; i < options.length; i++) if (value.equals(options[i])) return i;
    return none;
  }
  private static boolean bool(String value, boolean none) {
    return value == null ? none : value.equals("1") || value.equalsIgnoreCase("true");
  }
  private static int number(String value, int none) { return value == null ? none : (int) (value.startsWith("-") ? -digits(value.substring(1)) : digits(value)); }
  private static int unsigned(String value, int none) { return value == null ? none : (int) digits(value); }
  private static long digits(String value) {
    if (value.startsWith("0x") || value.startsWith("0X")) return Long.parseLong(value.substring(2), 16);
    if (value.startsWith("#")) return Long.parseLong(value.substring(1), 16);
    return value.length() > 1 && value.startsWith("0") ? Long.parseLong(value, 8) : Long.parseLong(value);
  }
  private static float real(String value, float none) { return value == null ? none : Float.parseFloat(value); }
}
