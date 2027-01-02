package dev.apksim.platformfixture;

import static dev.apksim.platformfixture.Facts.fact;

import android.content.Context;
import android.util.*;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.StringReader;
import java.io.StringWriter;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserException;
import org.xmlpull.v1.XmlPullParserFactory;
import org.xmlpull.v1.XmlSerializer;

final class Utils {
  private Utils() {}

  static void collections() {
    fact("arrayMap", () -> {
      ArrayMap<String, Integer> m = new ArrayMap<>();
      m.put("b", 2); m.put("a", 1); m.put("c", 3); m.put(null, 0); m.put("a", 9);
      Map<String, Integer> same = new HashMap<>(m);
      StringBuilder out = new StringBuilder(m + " " + m.size() + " " + m.keyAt(1) + m.valueAt(1) + m.indexOfKey("c") + m.indexOfKey("zz") + m.equals(same) + same.equals(m) + (m.hashCode() == same.hashCode()));
      for (Map.Entry<String, Integer> e : m.entrySet()) e.setValue(e.getValue() + 1);
      m.removeAt(0); m.remove("c");
      return out.append(m).append(m.keySet()).append(m.values()).append(m.containsKey("a")).append(m.getOrDefault("q", 7));
    });
    fact("arrayMap.range", () -> new ArrayMap<String, String>().size());
    fact("arraySet", () -> {
      ArraySet<String> s = new ArraySet<>(Arrays.asList("x", "y", "x"));
      s.add("w");
      String before = s.toString(); // javac before 19 asks for it only after the calls below (JDK-8273914)
      return before + " " + s.size() + s.contains("y") + s.valueAt(0) + s.indexOf("y") + s.remove("y") + s.remove("q") + new ArrayList<>(s) + s.equals(new java.util.HashSet<>(Arrays.asList("w", "x")));
    });
    fact("sparse", () -> {
      SparseArray<String> s = new SparseArray<>();
      s.put(5, "five"); s.append(9, "nine"); s.put(1, "one");
      SparseArray<String> copy = s.clone();
      copy.remove(5);
      return s + " " + copy + " " + s.size() + s.keyAt(1) + s.indexOfKey(7) + s.get(7, "none") + s.indexOfValue("nine");
    });
    fact("sparse.others", () -> {
      SparseBooleanArray b = new SparseBooleanArray(); b.put(3, true); b.put(1, false);
      SparseBooleanArray c = b.clone();
      SparseIntArray i = new SparseIntArray(); i.put(2, 20); i.put(1, 10);
      LongSparseArray<String> l = new LongSparseArray<>(); l.put(1L << 40, "far");
      SparseLongArray sl = new SparseLongArray(); sl.put(1, 7L);
      return b + " " + b.equals(c) + (b.hashCode() == c.hashCode()) + " " + i + i.indexOfValue(20) + " " + l + " " + sl + i.get(9, -1);
    });
    fact("pair", () -> Pair.create("a", 1) + " " + new Pair<>("a", 1).equals(Pair.create("a", 1)) + (new Pair<>("a", 1).hashCode() == Pair.create("a", 1).hashCode()) + Pair.create("f", "s").first + Pair.create("f", "s").second);
    fact("lru", () -> {
      LruCache<String, String> c = new LruCache<String, String>(4) {
        @Override protected int sizeOf(String k, String v) { return v.length(); }
        @Override protected String create(String k) { return k.startsWith("make") ? "mk" : null; }
      };
      c.put("a", "aa"); c.put("b", "bb"); c.get("a"); c.get("none"); c.put("c", "c");
      String before = c.snapshot() + " " + c;
      return before + " " + c.get("make1") + c.size();
    });
  }

  static void values() {
    fact("size", () -> new Size(3, 4) + " " + Size.parseSize("5x6") + Size.parseSize("7*8").getHeight() + new Size(1, 2).equals(new Size(1, 2)) + " " + new Size(1, 2).hashCode() + " " + new SizeF(1.5f, 2) + SizeF.parseSizeF("1x2.5"));
    fact("size.bad", () -> Size.parseSize("5by6"));
    fact("range", () -> {
      Range<Integer> r = new Range<>(1, 10);
      return r + " " + r.contains(10) + r.contains(11) + r.clamp(99) + r.intersect(5, 20) + r.extend(12) + r.equals(Range.create(1, 10)) + r.getUpper() + r.contains(Range.create(2, 3)) + " " + r.hashCode();
    });
    fact("range.bad", () -> new Range<>(2, 1));
    fact("rational", () -> new Rational(4, -6) + " " + new Rational(0, 5) + new Rational(3, 0) + Rational.NaN + new Rational(1, 2).equals(new Rational(2, 4)) + new Rational(1, 2).compareTo(new Rational(2, 3)) + new Rational(7, 2).intValue() + new Rational(1, 4).floatValue() + Rational.parseRational("16:9") + new Rational(16, 9).hashCode());
    fact("half", () -> Half.toFloat(Half.toHalf(1.0f / 3)) + " " + Half.toHalf(65504f) + " " + Half.toHalf(1e6f) + " " + Half.toHalf(-0f) + " " + Half.toFloat((short) 1) + " " + Half.valueOf(2.5f) + " " + Half.toHalf(1e-7f));
    fact("base64", () -> {
      byte[] all = new byte[60];
      for (int i = 0; i < all.length; i++) all[i] = (byte) (i * 7);
      return Base64.encodeToString(all, 0) + "|" + Base64.encodeToString(new byte[]{1, 2}, Base64.NO_WRAP) + "|" + Base64.encodeToString(new byte[]{-1, -2, -3, -4}, Base64.URL_SAFE | Base64.NO_PADDING | Base64.NO_WRAP) + "|"
          + Base64.encodeToString(new byte[]{1}, Base64.CRLF) + "|" + Base64.encodeToString(new byte[0], 0) + "|";
    });
    fact("base64.decode", () -> new Object[]{Base64.decode("AQ\nID", 0), Base64.decode("AQI=", 0), Base64.decode("AQI", 0), Base64.decode("_-4", Base64.URL_SAFE), Base64.decode("", 0), Base64.decode("AQ==", 0)});
    fact("base64.bad", () -> Base64.decode("A", 0));
    fact("base64.badPadding", () -> Base64.decode("AQ=", 0));
    fact("patterns", () -> {
      StringBuilder out = new StringBuilder();
      for (String s : new String[]{"a@b.co", "a@b", "a b@c.d", "x+y@z-w.org"}) out.append(Patterns.EMAIL_ADDRESS.matcher(s).matches());
      for (String s : new String[]{"https://example.com/a?b=c#d", "example.com", "http://1.2.3.4:80/", "not a url", "http://foo"}) out.append(' ').append(Patterns.WEB_URL.matcher(s).matches());
      for (String s : new String[]{"192.168.1.1", "256.1.1.1"}) out.append(' ').append(Patterns.IP_ADDRESS.matcher(s).matches());
      return out.append(' ').append(Patterns.PHONE.matcher("+1 (555) 123-4567").matches()).append(Patterns.DOMAIN_NAME.matcher("a.example.org").matches());
    });
    fact("stateSet", () -> StateSet.stateSetMatches(new int[]{1, -2}, new int[]{1, 3}) + " " + StateSet.stateSetMatches(new int[]{1, -2}, new int[]{1, 2}) + StateSet.isWildCard(new int[0]) + Arrays.toString(StateSet.trimStateSet(new int[]{1, 2, 3}, 2)));
    fact("typedValue", () -> {
      DisplayMetrics m = new DisplayMetrics();
      m.density = 3; m.scaledDensity = 3; m.xdpi = 480;
      int dip = 0x1001; // 16dip
      TypedValue v = new TypedValue();
      v.type = TypedValue.TYPE_DIMENSION; v.data = dip;
      return TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, 10, m) + " " + TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_MM, 25.4f, m) + " " + TypedValue.complexToDimensionPixelSize(dip, m) + " " + v.getDimension(m) + " " + v.coerceToString() + " " + v
          + TypedValue.coerceToString(TypedValue.TYPE_INT_COLOR_ARGB8, 0xff112233) + TypedValue.coerceToString(TypedValue.TYPE_INT_BOOLEAN, 1) + TypedValue.complexToFloat(dip);
    });
    fact("log", () -> Log.isLoggable("x", Log.INFO) + " " + Log.isLoggable("x", Log.DEBUG) + Log.getStackTraceString(null).length());
  }

  static void json() {
    fact("json.write", () -> {
      StringWriter out = new StringWriter();
      JsonWriter w = new JsonWriter(out);
      w.beginObject().name("a").value(1).name("b").value("q\"\n\u2028").name("c").beginArray().value(true).nullValue().value(1.5).endArray().name("d").beginObject().endObject().endObject();
      w.close();
      return out;
    });
    fact("json.indent", () -> {
      StringWriter out = new StringWriter();
      JsonWriter w = new JsonWriter(out);
      w.setIndent("  ");
      w.beginArray().value(1).beginObject().name("k").value(2).endObject().endArray().close();
      return out;
    });
    fact("json.nesting", () -> new JsonWriter(new StringWriter()).value(1));
    fact("json.read", () -> {
      JsonReader r = new JsonReader(new StringReader("{\"a\": 1, \"b\": [true, null, \"x\\u0041\\n\", 2.5e1], \"skip\": {\"deep\": [1, {\"z\": 2}]}, \"l\": 9999999999}"));
      List<Object> seen = new ArrayList<>();
      r.beginObject();
      while (r.hasNext()) {
        String name = r.nextName();
        seen.add(name);
        switch (name) {
          case "a": seen.add(r.nextInt()); break;
          case "b":
            r.beginArray(); seen.add(r.peek()); seen.add(r.nextBoolean()); seen.add(r.peek() == JsonToken.NULL); r.nextNull(); seen.add(r.nextString()); seen.add(r.nextDouble()); r.endArray(); break;
          case "l": seen.add(r.nextLong()); break;
          default: r.skipValue();
        }
      }
      r.endObject();
      seen.add(r.peek());
      return seen;
    });
    fact("json.wrongType", () -> { JsonReader r = new JsonReader(new StringReader("[1]")); r.beginArray(); return r.nextBoolean(); });
    fact("json.malformed", () -> { JsonReader r = new JsonReader(new StringReader("{a:1}")); r.beginObject(); try { return r.nextName(); } catch (MalformedJsonException e) { return "malformed " + e.getMessage(); } });
    fact("json.lenient", () -> { JsonReader r = new JsonReader(new StringReader("{a:'x';b=>y} // end")); r.setLenient(true); r.beginObject(); String s = r.nextName() + r.nextString() + r.nextName() + r.nextString(); r.endObject(); return s + r.peek(); });
  }

  static void xml() {
    fact("xml.events", () -> {
      XmlPullParser p = Xml.newPullParser();
      p.setInput(new StringReader("<?xml version='1.0'?><!-- c --><a xmlns='u' xmlns:n='v' x='1' n:y='&lt;2&#65;'>t &amp; <![CDATA[<raw>]]><b/><!-- in -->tail</a>"));
      StringBuilder out = new StringBuilder();
      for (int e = p.getEventType(); e != XmlPullParser.END_DOCUMENT; e = p.next()) {
        out.append(e).append(':').append(p.getDepth()).append(':').append(p.getName()).append(':').append(p.getNamespace()).append(':').append(p.getText()).append(':').append(p.getAttributeCount());
        if (e == XmlPullParser.START_TAG) for (int i = 0; i < p.getAttributeCount(); i++) out.append('[').append(p.getAttributeNamespace(i)).append('|').append(p.getAttributePrefix(i)).append('|').append(p.getAttributeName(i)).append('=').append(p.getAttributeValue(i)).append(']');
        out.append(' ');
      }
      return out;
    });
    fact("xml.text", () -> {
      XmlPullParser p = XmlPullParserFactory.newInstance().newPullParser();
      p.setInput(new ByteArrayInputStream("<l>\n <i id='1'>one</i> <i>two</i></l>".getBytes("UTF-8")), null);
      List<String> all = new ArrayList<>();
      p.nextTag(); p.require(XmlPullParser.START_TAG, null, "l");
      while (p.nextTag() == XmlPullParser.START_TAG) { String id = p.getAttributeValue(null, "id"); all.add(id + p.nextText() + p.getEventType()); }
      return all + " " + p.getName() + p.getLineNumber() + p.getInputEncoding();
    });
    fact("xml.tokens", () -> {
      XmlPullParser p = Xml.newPullParser();
      p.setInput(new StringReader("<a><!--c--><?pi x?>t&amp;<![CDATA[d]]> </a>"));
      StringBuilder out = new StringBuilder();
      for (int e = p.nextToken(); e != XmlPullParser.END_DOCUMENT; e = p.nextToken()) out.append(e).append(p.getText()).append(' ');
      return out;
    });
    fact("xml.mismatch", () -> { XmlPullParser p = Xml.newPullParser(); p.setInput(new StringReader("<a>\n<b></a>")); try { while (p.next() != 1) { } return "ended"; } catch (XmlPullParserException e) { return "line " + e.getLineNumber(); } });
    fact("xml.write", () -> {
      XmlSerializer s = Xml.newSerializer();
      StringWriter out = new StringWriter();
      s.setOutput(out);
      s.startDocument("UTF-8", true);
      s.startTag(null, "a").attribute(null, "k", "v\"<&").text("1 < 2 & 3").startTag(null, "b").endTag(null, "b").endTag(null, "a");
      s.endDocument();
      return out;
    });
    fact("xml.namespaces", () -> {
      XmlSerializer s = Xml.newSerializer();
      ByteArrayOutputStream out = new ByteArrayOutputStream();
      s.setOutput(out, "UTF-8");
      s.setPrefix("p", "urn:p");
      s.startTag("urn:p", "a").attribute("urn:p", "k", "v").startTag("", "c").text("\u00e9").endTag("", "c").endTag("urn:p", "a");
      s.flush();
      return out.toString("UTF-8");
    });
  }

  static void files(Context context) {
    fact("atomicFile", () -> {
      File base = new File(context.getFilesDir(), "atomic/f.txt");
      AtomicFile f = new AtomicFile(base);
      FileOutputStream out = f.startWrite();
      out.write("one".getBytes());
      f.finishWrite(out);
      out = f.startWrite();
      out.write("two".getBytes());
      f.failWrite(out);
      String text = new String(f.readFully());
      f.delete();
      return text + base.exists();
    });
  }
}
