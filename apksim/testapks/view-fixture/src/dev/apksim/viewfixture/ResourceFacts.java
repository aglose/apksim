package dev.apksim.viewfixture;

import static dev.apksim.viewfixture.Facts.say;

import android.content.Context;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.content.res.Resources;
import android.content.res.TypedArray;
import android.graphics.Color;
import android.graphics.drawable.BitmapDrawable;
import android.graphics.drawable.Drawable;
import android.text.Spanned;
import android.text.style.CharacterStyle;
import android.util.TypedValue;
import android.view.ContextThemeWrapper;
import java.util.Arrays;
import java.util.Locale;

final class ResourceFacts {
  static void run(Context c) {
    Resources r = c.getResources();
    for (int id : new int[] {R.dimen.gap, R.dimen.tiny, R.dimen.minus, R.dimen.points, R.dimen.letters, R.dimen.mm, R.dimen.inch, R.dimen.sized, R.dimen.usual})
      say("dimen." + r.getResourceEntryName(id), () -> r.getDimension(id) + " " + r.getDimensionPixelSize(id) + " " + r.getDimensionPixelOffset(id));
    say("float.ratio", () -> { TypedValue v = new TypedValue(); r.getValue(R.dimen.ratio, v, true); return v.getFloat() + " " + r.getFloat(R.dimen.ratio); });
    say("fraction", () -> r.getFraction(R.fraction.half, 80, 200) + " " + r.getFraction(R.fraction.parent, 80, 200));
    say("string.alias", () -> r.getString(R.string.alias));
    say("string.format", () -> r.getString(R.string.hello, "Ann", 3));
    say("string.escaped", () -> r.getString(R.string.escaped));
    say("string.quoted", () -> "[" + r.getString(R.string.quoted) + "]");
    say("string.styled", () -> {
      Spanned s = (Spanned) r.getText(R.string.styled);
      Object[] spans = s.getSpans(0, s.length(), CharacterStyle.class);
      String[] out = new String[spans.length];
      for (int i = 0; i < spans.length; i++) out[i] = spans[i].getClass().getSimpleName() + s.getSpanStart(spans[i]) + "-" + s.getSpanEnd(spans[i]) + "/" + s.getSpanFlags(spans[i]);
      Arrays.sort(out);
      return s + Arrays.toString(out);
    });
    for (int n : new int[] {0, 1, 2}) say("plural." + n, () -> r.getQuantityString(R.plurals.songs, n, n) + " " + r.getQuantityText(R.plurals.songs, n));
    say("array.strings", () -> Arrays.toString(r.getStringArray(R.array.planets)));
    say("array.ints", () -> Arrays.toString(r.getIntArray(R.array.numbers)));
    say("array.mixed", () -> {
      TypedArray a = c.obtainStyledAttributes(new int[0]);
      a.recycle();
      a = r.obtainTypedArray(R.array.mixed);
      String s = a.length() + " " + Integer.toHexString(a.getColor(0, 0)) + " " + a.getDimensionPixelSize(1, 0) + " " + a.getType(2) + " " + (a.getResourceId(3, 0) == R.drawable.low) + " " + a.getBoolean(4, false);
      a.recycle();
      return s;
    });
    for (int id : new int[] {R.string.where, R.string.night, R.string.wide, R.string.density, R.string.version}) say("string." + r.getResourceEntryName(id), () -> r.getString(id));
    say("bool.tablet", () -> r.getBoolean(R.bool.tablet));
    say("config.night", () -> with(c, k -> k.uiMode = k.uiMode & ~Configuration.UI_MODE_NIGHT_MASK | Configuration.UI_MODE_NIGHT_YES).getString(R.string.night));
    say("config.land", () -> with(c, k -> k.orientation = Configuration.ORIENTATION_LANDSCAPE).getString(R.string.where));
    say("config.sw", () -> with(c, k -> k.smallestScreenWidthDp = 700).getBoolean(R.bool.tablet));
    say("config.de", () -> with(c, k -> k.setLocale(Locale.GERMAN)).getString(R.string.where));
    say("config.density", () -> { Resources d = with(c, k -> k.densityDpi = 160); return d.getDimension(R.dimen.gap) + " " + d.getString(R.string.density) + " " + d.getDrawable(R.drawable.both, null).getIntrinsicWidth(); });
    say("config.font", () -> with(c, k -> k.fontScale = 1.5f).getDimension(R.dimen.letters));
    say("name", () -> r.getResourceName(R.string.plain) + " " + r.getResourceTypeName(R.id.tag_key) + " " + r.getResourcePackageName(R.id.tag_key) + " " + (r.getIdentifier("plain", "string", c.getPackageName()) == R.string.plain) + " " + r.getIdentifier("nothing", "string", c.getPackageName()) + " " + (r.getIdentifier("android:string/ok", null, null) == android.R.string.ok));
    say("missing", () -> r.getString(0x7f990001));
    say("wrongType", () -> r.getDrawable(R.string.plain, null));
    say("value", () -> { TypedValue v = new TypedValue(); r.getValue(R.color.ink, v, true); return v.type + " " + Integer.toHexString(v.data) + " " + v.coerceToString(); });
    say("value.file", () -> { TypedValue v = new TypedValue(); r.getValue(R.drawable.both, v, true); return v.type + " " + v.density + " " + String.valueOf(v.string).endsWith("both.png"); });
    say("color.short", () -> Integer.toHexString(r.getColor(R.color.short_ink, null)));
    say("color.states", () -> {
      ColorStateList l = c.getColorStateList(R.color.state_text);
      return Integer.toHexString(l.getDefaultColor()) + " " + Integer.toHexString(l.getColorForState(new int[] {android.R.attr.state_checked, android.R.attr.state_enabled}, 0)) + " " + Integer.toHexString(l.getColorForState(new int[] {-android.R.attr.state_enabled}, 0)) + " " + l.isStateful() + " " + l.isOpaque();
    });

    say("theme.attr", () -> attr(c, R.attr.accentish));
    say("theme.overlay", () -> attr(new ContextThemeWrapper(c, R.style.Overlay), R.attr.accentish));
    say("theme.style", () -> { TypedValue v = new TypedValue(); return c.getTheme().resolveAttribute(R.attr.badgeStyle, v, false) + " " + v.type + " " + (v.data == R.style.Badge_Theme); });
    say("theme.missing", () -> c.getTheme().resolveAttribute(R.attr.badgeFont, new TypedValue(), true));
    badge("styled.theme", c, R.attr.badgeStyle, 0);
    badge("styled.default", c, 0, R.style.Badge);
    badge("styled.loud", c, 0, R.style.Badge_Theme_Loud);
    badge("styled.both", c, R.attr.badgeStyle, R.style.Badge_Theme_Loud);
    say("styled.applyForce", () -> {
      Resources.Theme t = r.newTheme();
      t.applyStyle(R.style.App, true);
      t.applyStyle(R.style.Overlay, false);
      TypedValue v = new TypedValue();
      t.resolveAttribute(R.attr.accentish, v, true);
      String kept = Integer.toHexString(v.data);
      t.applyStyle(R.style.Overlay, true);
      t.resolveAttribute(R.attr.accentish, v, true);
      return kept + " " + Integer.toHexString(v.data);
    });
    say("applyDimension", () -> TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, 13, r.getDisplayMetrics()) + " " + TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_MM, 3, r.getDisplayMetrics()));
    for (int id : new int[] {R.drawable.low, R.drawable.high, R.drawable.plain, R.drawable.both, R.drawable.box, R.drawable.layers, R.drawable.tile, R.drawable.states, R.drawable.inset})
      say("drawable." + r.getResourceEntryName(id), () -> {
        Drawable d = c.getDrawable(id);
        android.graphics.Rect p = new android.graphics.Rect();
        boolean pads = d.getPadding(p);
        return d.getClass().getSimpleName() + " " + d.getIntrinsicWidth() + "x" + d.getIntrinsicHeight() + " min " + d.getMinimumWidth() + "x" + d.getMinimumHeight() + " " + pads + p.toShortString() + " " + d.isStateful() + (d instanceof BitmapDrawable ? " " + ((BitmapDrawable) d).getBitmap().getWidth() + "@" + ((BitmapDrawable) d).getBitmap().getDensity() : "");
      });
    say("platform.colors", () -> attr(c, android.R.attr.colorAccent) + " " + attr(c, android.R.attr.textColorPrimary) + " " + attr(c, android.R.attr.colorBackground) + " " + attr(c, android.R.attr.colorControlNormal));
  }

  private static void badge(String name, Context c, int attr, int style) {
    say(name, () -> {
      TypedArray a = c.obtainStyledAttributes(null, R.styleable.Badge, attr, style);
      String out = a.getString(R.styleable.Badge_badgeText) + " " + a.getDimension(R.styleable.Badge_badgeSize, -1) + " " + Integer.toHexString(a.getColor(R.styleable.Badge_badgeColor, 0)) + " " + a.getInt(R.styleable.Badge_badgeMode, -1) + " "
          + a.getInt(R.styleable.Badge_badgeSides, -1) + " " + a.getFraction(R.styleable.Badge_badgeShare, 10, 100, -1) + " " + a.getInteger(R.styleable.Badge_badgeCount, -1) + " " + a.getFloat(R.styleable.Badge_badgeRatio, -1) + " " + a.hasValue(R.styleable.Badge_badgeOn) + " " + a.getIndexCount();
      a.recycle();
      return out;
    });
  }

  private static String attr(Context c, int attr) {
    TypedValue v = new TypedValue();
    if (!c.getTheme().resolveAttribute(attr, v, true)) return "none";
    return v.resourceId != 0 && v.type == TypedValue.TYPE_STRING ? Integer.toHexString(c.getColorStateList(v.resourceId).getDefaultColor()) : Integer.toHexString(v.data);
  }

  interface Change { void to(Configuration k); }
  static Resources with(Context c, Change change) {
    Configuration k = new Configuration(c.getResources().getConfiguration());
    change.to(k);
    return c.createConfigurationContext(k).getResources();
  }
}
