package android.preference;

import android.content.Context;
import android.content.Intent;
import android.content.res.XmlResourceParser;
import android.util.AttributeSet;
import android.util.Xml;
import java.io.IOException;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserException;

/** Reads res/xml preference screens. */
final class Inflater {
  private final Context context;
  private final PreferenceManager manager;

  Inflater(Context context, PreferenceManager manager) {
    this.context = context;
    this.manager = manager;
  }

  PreferenceGroup inflate(int resource, PreferenceGroup root) {
    try (XmlResourceParser parser = context.getResources().getXml(resource)) {
      AttributeSet attrs = Xml.asAttributeSet(parser);
      int type;
      while ((type = parser.next()) != XmlPullParser.START_TAG && type != XmlPullParser.END_DOCUMENT) {}
      if (type != XmlPullParser.START_TAG) throw new android.view.InflateException(parser.getPositionDescription() + ": No start tag found!");
      Preference first = make(parser.getName(), attrs);
      PreferenceGroup top;
      if (root == null) {
        top = (PreferenceGroup) first;
        top.onAttachedToHierarchy(manager);
      } else top = root;
      children(parser, first instanceof PreferenceGroup g && root == null ? g : top, attrs);
      return top;
    } catch (XmlPullParserException | IOException e) {
      throw new android.view.InflateException(e.getMessage(), e);
    }
  }

  private void children(XmlPullParser parser, Preference into, AttributeSet attrs) throws XmlPullParserException, IOException {
    int depth = parser.getDepth(), type;
    while (((type = parser.next()) != XmlPullParser.END_TAG || parser.getDepth() > depth) && type != XmlPullParser.END_DOCUMENT) {
      if (type != XmlPullParser.START_TAG) continue;
      String tag = parser.getName();
      if (tag.equals("intent")) into.setIntent(Intent.parseIntent(context.getResources(), parser, attrs));
      else if (tag.equals("extra")) {
        context.getResources().parseBundleExtra("extra", attrs, into.getExtras());
        int at = parser.getDepth();
        while ((type = parser.next()) != XmlPullParser.END_DOCUMENT && (type != XmlPullParser.END_TAG || parser.getDepth() > at)) {}
      } else {
        Preference p = make(tag, attrs);
        ((PreferenceGroup) into).addItemFromInflater(p);
        children(parser, p, attrs);
      }
    }
  }

  private Preference make(String tag, AttributeSet attrs) {
    try {
      if (tag.equals("PreferenceScreen")) return new PreferenceScreen(context, attrs);
      Class<?> type = context.getClassLoader().loadClass(tag.indexOf('.') < 0 ? "android.preference." + tag : tag);
      var constructor = type.getConstructor(Context.class, AttributeSet.class);
      constructor.setAccessible(true);
      return (Preference) constructor.newInstance(context, attrs);
    } catch (java.lang.reflect.InvocationTargetException e) {
      if (e.getCause() instanceof Error error) throw error;
      throw new android.view.InflateException(attrs.getPositionDescription() + ": Error inflating class " + tag, e.getCause());
    } catch (ReflectiveOperationException e) {
      throw new android.view.InflateException(attrs.getPositionDescription() + ": Error inflating class " + tag, e);
    }
  }
}
