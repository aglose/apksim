package com.android.internal;

import android.content.res.Resources;
import android.view.View;

/** The platform's own resources by name, and attributes of its styles that no public class names. */
public final class Res {
  public static final int solidColor = 0x0101034a, defaultQueryHint = 0x01120036, selectionDivider = 0x011200ef, selectionDividersDistance = 0x011200f0,
      internalLayout = 0x0112006d, internalMinHeight = 0x01120070, internalMaxHeight = 0x0112006e, internalMinWidth = 0x01120071,
      internalMaxWidth = 0x0112006f, virtualButtonPressedDrawable = 0x01120123, hideWheelUntilFocused = 0x01120067,
      headerTextColor = 0x01120066, dialogMode = 0x01120038, monthTextAppearance = 0x0112009c, daySelectorColor = 0x01120035,
      dayHighlightColor = 0x01120034, legacyLayout = 0x01120082, tabLayout = 0x011200ff;

  private Res() {}

  public static int id(String type, String name) {
    int id = Resources.getSystem().getIdentifier(name, type, "android");
    if (id == 0) throw new UnsupportedOperationException("platform resource " + type + "/" + name);
    return id;
  }
  public static int layout(String name) { return id("layout", name); }
  public static int string(String name) { return id("string", name); }
  public static int dimen(String name) { return id("dimen", name); }
  public static int drawable(String name) { return id("drawable", name); }

  public static <T extends View> T find(View in, String name) {
    T v = in.findViewById(id("id", name));
    if (v == null) throw new IllegalStateException("no " + name + " in the layout");
    return v;
  }
}
