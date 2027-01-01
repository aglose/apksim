package android.transition;

import android.content.Context;
import android.content.res.Resources;
import android.content.res.TypedArray;
import android.util.AttributeSet;
import android.util.Xml;
import android.view.InflateException;
import android.view.ViewGroup;
import java.io.IOException;
import java.util.Arrays;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserException;

/** Transitions from resources. */
public class TransitionInflater {
  private final Context context;
  private TransitionInflater(Context context) { this.context = context; }
  public static TransitionInflater from(Context context) { return new TransitionInflater(context); }

  public Transition inflateTransition(int resource) {
    try (android.content.res.XmlResourceParser p = context.getResources().getXml(resource)) {
      return read(p, Xml.asAttributeSet(p), null);
    } catch (XmlPullParserException e) { throw new InflateException(e.getMessage(), e);
    } catch (IOException e) { throw new InflateException(p(resource) + e.getMessage(), e); }
  }
  private String p(int resource) { try { return context.getResources().getResourceName(resource) + ": "; } catch (Resources.NotFoundException e) { return ""; } }
  public TransitionManager inflateTransitionManager(int resource, ViewGroup root) {
    try (android.content.res.XmlResourceParser p = context.getResources().getXml(resource)) {
      AttributeSet attrs = Xml.asAttributeSet(p);
      TransitionManager m = null;
      int depth = p.getDepth();
      for (int type; ((type = p.next()) != XmlPullParser.END_TAG || p.getDepth() > depth) && type != XmlPullParser.END_DOCUMENT;) {
        if (type != XmlPullParser.START_TAG) continue;
        if (p.getName().equals("transitionManager")) { m = new TransitionManager(); continue; }
        if (!p.getName().equals("transition") || m == null) throw new RuntimeException("Unknown scene name: " + p.getName());
        int[] in = ArcMotion.sorted(new int[] {android.R.attr.transition, android.R.attr.fromScene, android.R.attr.toScene});
        TypedArray a = context.obtainStyledAttributes(attrs, in);
        int t = a.getResourceId(Arrays.binarySearch(in, android.R.attr.transition), -1), from = a.getResourceId(Arrays.binarySearch(in, android.R.attr.fromScene), -1), to = a.getResourceId(Arrays.binarySearch(in, android.R.attr.toScene), -1);
        a.recycle();
        Scene b = to < 0 ? null : Scene.getSceneForLayout(root, to, context);
        if (t < 0) continue;
        if (b == null) throw new RuntimeException("No toScene for transition ID " + t);
        if (from < 0) m.setTransition(b, inflateTransition(t)); else m.setTransition(Scene.getSceneForLayout(root, from, context), b, inflateTransition(t));
      }
      return m;
    } catch (XmlPullParserException | IOException e) { throw new InflateException(e.getMessage(), e); }
  }

  private Transition read(XmlPullParser p, AttributeSet attrs, Transition above) throws XmlPullParserException, IOException {
    Transition made = null;
    TransitionSet set = above instanceof TransitionSet ? (TransitionSet) above : null;
    int depth = p.getDepth();
    for (int type; ((type = p.next()) != XmlPullParser.END_TAG || p.getDepth() > depth) && type != XmlPullParser.END_DOCUMENT;) {
      if (type != XmlPullParser.START_TAG) continue;
      switch (p.getName()) {
        case "fade": made = new Fade(context, attrs); break;
        case "changeBounds": made = new ChangeBounds(context, attrs); break;
        case "slide": made = new Slide(context, attrs); break;
        case "explode": made = new Explode(context, attrs); break;
        case "changeImageTransform": made = new ChangeImageTransform(context, attrs); break;
        case "changeTransform": made = new ChangeTransform(context, attrs); break;
        case "changeClipBounds": made = new ChangeClipBounds(context, attrs); break;
        case "autoTransition": made = new AutoTransition(context, attrs); break;
        case "changeScroll": made = new ChangeScroll(context, attrs); break;
        case "transitionSet": made = new TransitionSet(context, attrs); break;
        case "transition": made = (Transition) custom(attrs, Transition.class, "transition"); break;
        case "targets": targets(p, attrs, above); continue;
        case "arcMotion": above.setPathMotion(new ArcMotion(context, attrs)); continue;
        case "pathMotion": above.setPathMotion((PathMotion) custom(attrs, PathMotion.class, "pathMotion")); continue;
        case "patternPathMotion": above.setPathMotion(new PatternPathMotion(context, attrs)); continue;
        default: throw new RuntimeException("Unknown scene name: " + p.getName());
      }
      if (!p.isEmptyElementTag()) read(p, attrs, made);
      if (set != null) { set.addTransition(made); made = null; }
      else if (above != null) throw new InflateException("Could not add transition to another transition.");
    }
    return made;
  }
  private Object custom(AttributeSet attrs, Class<?> wanted, String tag) {
    String name = attrs.getAttributeValue(null, "class");
    if (name == null) throw new InflateException(tag + " tag must have a 'class' attribute");
    try { return context.getClassLoader().loadClass(name).asSubclass(wanted).getConstructor(Context.class, AttributeSet.class).newInstance(context, attrs); }
    catch (ReflectiveOperationException e) { throw new InflateException("Could not instantiate " + wanted + " class " + name, e); }
  }
  private void targets(XmlPullParser p, AttributeSet attrs, Transition t) throws XmlPullParserException, IOException {
    int depth = p.getDepth();
    for (int type; ((type = p.next()) != XmlPullParser.END_TAG || p.getDepth() > depth) && type != XmlPullParser.END_DOCUMENT;) {
      if (type != XmlPullParser.START_TAG) continue;
      if (!p.getName().equals("target")) throw new RuntimeException("Unknown scene name: " + p.getName());
      int[] in = ArcMotion.sorted(new int[] {android.R.attr.targetClass, android.R.attr.targetId, android.R.attr.excludeId, android.R.attr.excludeClass, android.R.attr.targetName, android.R.attr.excludeName});
      TypedArray a = context.obtainStyledAttributes(attrs, in);
      int id = a.getResourceId(Arrays.binarySearch(in, android.R.attr.targetId), 0), not = a.getResourceId(Arrays.binarySearch(in, android.R.attr.excludeId), 0);
      String name = a.getString(Arrays.binarySearch(in, android.R.attr.targetName)), notName = a.getString(Arrays.binarySearch(in, android.R.attr.excludeName));
      String kind = a.getString(Arrays.binarySearch(in, android.R.attr.targetClass)), notKind = a.getString(Arrays.binarySearch(in, android.R.attr.excludeClass));
      a.recycle();
      try {
        if (id != 0) t.addTarget(id);
        else if (not != 0) t.excludeTarget(not, true);
        else if (name != null) t.addTarget(name);
        else if (notName != null) t.excludeTarget(notName, true);
        else if (notKind != null) t.excludeTarget(context.getClassLoader().loadClass(notKind), true);
        else if (kind != null) t.addTarget(context.getClassLoader().loadClass(kind));
      } catch (ClassNotFoundException e) { throw new RuntimeException("Could not create " + (kind != null ? kind : notKind), e); }
    }
  }
}
