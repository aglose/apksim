package android.content.res;

import android.R.attr;
import android.content.ComponentName;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.util.AttributeSet;
import android.util.TypedValue;
import java.io.IOException;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserException;

/** The extra and intent elements of settings screens, headers and shortcuts. The engine's Resources and Intent call it. */
final class Tags {
  private Tags() {}

  static void extra(Resources r, String tag, AttributeSet attrs, Bundle out) throws XmlPullParserException {
    TypedArray a = r.obtainAttributes(attrs, new int[]{attr.name, attr.value});
    try {
      String name = a.getString(0);
      if (name == null) throw wrong(tag, "requires an android:name attribute", attrs);
      TypedValue v = a.peekValue(1);
      if (v == null) throw wrong(tag, "requires an android:value or android:resource attribute", attrs);
      if (v.type == TypedValue.TYPE_STRING) out.putCharSequence(name, v.coerceToString());
      else if (v.type == TypedValue.TYPE_INT_BOOLEAN) out.putBoolean(name, v.data != 0);
      else if (v.type >= TypedValue.TYPE_FIRST_INT && v.type <= TypedValue.TYPE_LAST_INT) out.putInt(name, v.data);
      else if (v.type == TypedValue.TYPE_FLOAT) out.putFloat(name, v.getFloat());
      else throw wrong(tag, "only supports string, integer, float, color, and boolean", attrs);
    } finally { a.recycle(); }
  }
  static void extras(Resources r, XmlResourceParser parser, Bundle out) throws XmlPullParserException, IOException {
    int depth = parser.getDepth(), type;
    while ((type = parser.next()) != XmlPullParser.END_DOCUMENT && (type != XmlPullParser.END_TAG || parser.getDepth() > depth)) {
      if (type != XmlPullParser.START_TAG) continue;
      if (parser.getName().equals("extra")) extra(r, "extra", parser, out);
      skip(parser);
    }
  }
  private static XmlPullParserException wrong(String tag, String what, AttributeSet attrs) {
    return new XmlPullParserException("<" + tag + "> " + what + " at " + attrs.getPositionDescription());
  }

  static Intent intent(Resources r, XmlPullParser parser, AttributeSet attrs) throws XmlPullParserException, IOException {
    Intent intent = new Intent();
    // In the order of their numbers, as obtainAttributes wants them.
    TypedArray a = r.obtainAttributes(attrs, new int[]{attr.targetPackage, attr.mimeType, attr.targetClass, attr.action, attr.data, attr.identifier});
    intent.setAction(a.getString(3));
    String data = a.getString(4), pkg = a.getString(0), name = a.getString(2);
    intent.setDataAndType(data == null ? null : Uri.parse(data), a.getString(1));
    intent.setIdentifier(a.getString(5));
    if (pkg != null && name != null) intent.setComponent(new ComponentName(pkg, name));
    a.recycle();
    int depth = parser.getDepth(), type;
    while ((type = parser.next()) != XmlPullParser.END_DOCUMENT && (type != XmlPullParser.END_TAG || parser.getDepth() > depth)) {
      if (type != XmlPullParser.START_TAG) continue;
      if (parser.getName().equals("categories")) {
        TypedArray c = r.obtainAttributes(attrs, new int[]{attr.name});
        String category = c.getString(0);
        c.recycle();
        if (category != null) intent.addCategory(category);
      } else if (parser.getName().equals("extra")) {
        Bundle extras = new Bundle();
        extra(r, "extra", attrs, extras);
        intent.putExtras(extras);
      }
      skip(parser);
    }
    return intent;
  }
  private static void skip(XmlPullParser parser) throws XmlPullParserException, IOException {
    int depth = parser.getDepth(), type;
    while ((type = parser.next()) != XmlPullParser.END_DOCUMENT && (type != XmlPullParser.END_TAG || parser.getDepth() > depth)) {}
  }
}
