package dev.apksim.art;

import static dev.apksim.art.Gfx.f;

import dev.apksim.art.GuestCanvas.Ink;
import dev.apksim.art.Vm.Obj;

/** Spans that draw or measure something of their own: pictures, quote stripes, tab stops, line heights and backgrounds. */
final class Spans {
  private static final String STYLE = "Landroid/text/style/", RECT = "Landroid/graphics/Rect;";
  private static final String FONT = "Landroid/graphics/Paint$FontMetricsInt;";

  /** Answers MISSING for a type or method that is not one of these. */
  static Object invoke(Vm vm, String type, Obj self, String method, Object[] a) {
    String name = method.substring(0, method.indexOf('('));
    Object[] v = (Object[]) self.data;
    switch (type) {
      case "QuoteSpan" -> {
        int stripe = v.length >= 3 ? (int) v[1] : 2, gap = v.length >= 3 ? (int) v[2] : 2, color = v.length > 0 && v[0] instanceof Integer c ? c : 0xff0000ff;
        switch (name) {
          case "getLeadingMargin" -> { return stripe + gap; }
          case "getColor" -> { return color; }
          case "getStripeWidth" -> { return stripe; }
          case "getGapWidth" -> { return gap; }
          case "drawLeadingMargin" -> {
            int x = (int) a[2], end = x + (int) a[3] * stripe;
            rect(vm, a[0], Math.min(x, end), (int) a[4], Math.max(x, end), (int) a[6], color);
            return null;
          }
        }
      }
      case "ImageSpan", "DynamicDrawableSpan" -> { return picture(vm, type, self, v, name, a); }
      case "DrawableMarginSpan", "IconMarginSpan" -> {
        boolean icon = type.startsWith("Icon");
        int pad = v.length > 1 ? (int) v[1] : 0;
        Obj d = icon ? null : (Obj) v[0];
        int w = icon ? Bitmaps.image(v[0]).getWidth() : Drawables.width(vm, d), h = icon ? Bitmaps.image(v[0]).getHeight() : Drawables.height(vm, d);
        switch (name) {
          case "getLeadingMargin" -> { return w + pad; }
          case "drawLeadingMargin" -> {
            int first = GuestText.of(a[7]) == null ? 0 : GuestText.of(a[7]).span(self).start();
            // The picture hangs from the first line of the text it marks.
            if ((int) a[8] > first || first >= (int) a[9]) return null;
            int x = (int) a[3] < 0 ? (int) a[2] - w : (int) a[2], top = (int) a[4];
            if (icon) vm.call(a[0], "drawBitmap", "(Landroid/graphics/Bitmap;FFLandroid/graphics/Paint;)V", v[0], Gfx.bits(x), Gfx.bits(top), a[1]);
            else {
              Drawables.bounds(vm, d, x, top, x + w, top + h);
              vm.call(d, "draw", GuestCanvas.DRAW, a[0]);
            }
            return null;
          }
          case "chooseHeight" -> {
            GuestText text = GuestText.of(a[0]);
            Obj m = (Obj) a[5];
            if (text != null && text.span(self) != null && text.span(self).end() == (int) a[2]) {
              int down = Geometry.get(m, "descent"), low = Geometry.get(m, "bottom"), start = (int) a[4], begin = (int) a[3];
              int need = h - (start + down - Geometry.get(m, "ascent") - begin);
              if (need > 0) m.fields.put("descent", down + need);
              need = h - (start + low - Geometry.get(m, "top") - begin);
              if (need > 0) m.fields.put("bottom", low + need);
            }
            return null;
          }
        }
      }
      case "LineHeightSpan$Standard" -> {
        if (name.equals("getHeight")) return v[0];
        if (name.equals("chooseHeight")) {
          Obj m = (Obj) a[5];
          int up = Geometry.get(m, "ascent"), down = Geometry.get(m, "descent"), old = down - up;
          if (old <= 0) return null;
          down = (int) Math.round(down * (double) (int) v[0] / old);
          m.fields.put("descent", down);
          m.fields.put("ascent", down - (int) v[0]);
          return null;
        }
      }
      case "LineBackgroundSpan$Standard" -> {
        if (name.equals("getColor")) return v[0];
        if (name.equals("drawBackground")) {
          rect(vm, a[0], (int) a[2], (int) a[4], (int) a[3], (int) a[6], (int) v[0]);
          return null;
        }
      }
      case "TabStopSpan$Standard" -> { if (name.equals("getTabStop")) return v[0]; }
      case "MaskFilterSpan" -> { if (name.equals("getMaskFilter")) return v[0]; }
      case "SubscriptSpan", "SuperscriptSpan", "UnderlineSpan", "StrikethroughSpan" -> {}
      case "LocaleSpan" -> { if (name.equals("getLocale")) return v[0]; }
      case "TextAppearanceSpan" -> {
        Object[] style = appearance(vm, self);
        switch (name) {
          case "getFamily" -> { return style[0]; }
          case "getTextStyle" -> { return style[1]; }
          case "getTextSize" -> { return style[2]; }
          case "getTextColor" -> { return style[3]; }
          case "getLinkTextColor" -> { return style[4]; }
        }
      }
    }
    return Platform.MISSING;
  }

  /** Change a TextPaint. False for a type whose effect is described elsewhere. */
  static boolean apply(Vm vm, String type, Obj self, Obj paint, Ink ink, boolean draw) {
    switch (type) {
      case "MaskFilterSpan" -> ink.mask = (Obj) ((Object[]) self.data)[0];
      case "TextAppearanceSpan" -> {
        Object[] style = appearance(vm, self);
        if (style[0] != null || (int) style[1] != 0) {
          Typefaces.Face old = Typefaces.face(ink.typeface);
          int wanted = old.style() | (int) style[1];
          ink.typeface = (Obj) Typefaces.invoke(vm, Typefaces.TYPE, null, "create(Ljava/lang/String;I)" + Typefaces.TYPE,
              new Object[]{style[0] == null ? old.name() : style[0], wanted});
        }
        if ((int) style[2] > 0) ink.textSize = (int) style[2];
        if (!draw) return true;
        int[] states = paint.fields != null && paint.fields.get("drawableState") instanceof int[] now ? now : new int[0];
        if (style[3] != null) ink.color = Colors.at((Obj) style[3], states);
        if (style[4] != null) SpanTypes.put(paint, "linkColor", Colors.at((Obj) style[4], states));
      }
      default -> { return false; }
    }
    return true;
  }

  /** Family, style bits, size in pixels, text color list and link color list. */
  private static Object[] appearance(Vm vm, Obj self) {
    Object[] v = (Object[]) self.data;
    if (v.length == 0 || !(v[0] instanceof Obj context) || !vm.isInstance(context, "Landroid/content/Context;"))
      return v.length == 5 ? v : new Object[]{null, 0, 0, null, null};
    if (self.fields != null && self.fields.get("@style") instanceof Object[] known) return known;
    int[] wanted = {0x01010095, 0x01010096, 0x01010097, 0x01010098, 0x0101009b, 0x010103ac};
    Obj array = (Obj) vm.call(context, "obtainStyledAttributes", "(I[I)" + Themes.ARRAY, v[1], wanted);
    String family = (String) vm.call(array, "getString", "(I)Ljava/lang/String;", 5);
    if (family == null) family = switch ((int) vm.call(array, "getInt", "(II)I", 1, 0)) { case 1 -> "sans"; case 2 -> "serif"; case 3 -> "monospace"; default -> null; };
    Object[] out = {family, vm.call(array, "getInt", "(II)I", 2, 0), vm.call(array, "getDimensionPixelSize", "(II)I", 0, -1),
        vm.call(array, "getColorStateList", "(I)" + Colors.LIST, 3), vm.call(array, "getColorStateList", "(I)" + Colors.LIST, 4)};
    vm.call(array, "recycle", "()V");
    if (self.fields == null) self.fields = new java.util.HashMap<>();
    self.fields.put("@style", out);
    return out;
  }

  private static void rect(Vm vm, Object canvas, int l, int t, int r, int b, int color) {
    Obj paint = new Obj(Gfx.PAINT);
    paint.data = new Ink(color);
    vm.call(canvas, "drawRect", "(FFFFLandroid/graphics/Paint;)V", Gfx.bits(l), Gfx.bits(t), Gfx.bits(r), Gfx.bits(b), paint);
  }

  // ---- ImageSpan and DynamicDrawableSpan ----

  private static Object picture(Vm vm, String type, Obj self, Object[] v, String name, Object[] a) {
    switch (name) {
      case "getVerticalAlignment" -> { return alignment(type, v); }
      case "getSource" -> {
        for (Object o : v) if (o instanceof String s) return s;
        return v.length > 1 && v[1] instanceof Obj o && !vm.isInstance(o, "Landroid/graphics/Bitmap;") ? vm.call(o, "toString", "()Ljava/lang/String;") : null;
      }
      case "getDrawable" -> { return type.equals("ImageSpan") ? drawable(vm, self, v) : Platform.MISSING; }
      case "getSize", "draw" -> {}
      default -> { return Platform.MISSING; }
    }
    // The span keeps one drawable, as its own class does behind a soft reference.
    if (self.fields == null) self.fields = new java.util.HashMap<>();
    Obj d = (Obj) self.fields.get("@drawable");
    if (d == null) self.fields.put("@drawable", d = (Obj) vm.call(self, "getDrawable", "()" + Drawables.BASE));
    Obj box = (Obj) vm.call(d, "getBounds", "()" + RECT);
    if (name.equals("getSize")) {
      if (a[4] instanceof Obj m) {
        if (m.fields == null) m.fields = new java.util.HashMap<>();
        m.fields.put("ascent", -Geometry.get(box, "bottom"));
        m.fields.put("descent", 0);
        m.fields.put("top", -Geometry.get(box, "bottom"));
        m.fields.put("bottom", 0);
      }
      return Geometry.get(box, "right");
    }
    int top = (int) a[5], bottom = (int) a[7], down = Geometry.get(box, "bottom"), align = alignment(type, v);
    int y = align == 2 ? top + (bottom - top) / 2 - (down - Geometry.get(box, "top")) / 2 : bottom - down;
    if (align == 1) y -= TextLayouts.metricsInt((Ink) ((Obj) a[8]).data)[1];
    vm.call(a[0], "save", "()I");
    vm.call(a[0], "translate", "(FF)V", a[4], Gfx.bits(y));
    vm.call(d, "draw", GuestCanvas.DRAW, a[0]);
    vm.call(a[0], "restore", "()V");
    return null;
  }

  private static int alignment(String type, Object[] v) {
    if (type.equals("DynamicDrawableSpan")) return v.length == 0 ? 0 : (int) v[0];
    // An integer behind a context alone is a resource, the last one of three arguments is the alignment.
    if (v.length == 3 && v[2] instanceof Integer i) return i;
    return v.length == 2 && v[1] instanceof Integer i && (((Obj) v[0]).data instanceof Drawables || ((Obj) v[0]).type.equals("Landroid/graphics/Bitmap;")) ? i : 0;
  }

  private static Obj drawable(Vm vm, Obj self, Object[] v) {
    Obj first = (Obj) v[0];
    if (vm.isInstance(first, Drawables.BASE)) return first;
    if (self.fields != null && self.fields.get("@source") instanceof Obj made) return made;
    Obj d;
    if (vm.isInstance(first, "Landroid/graphics/Bitmap;")) d = Drawables.bitmap(vm, first);
    else if (v[1] instanceof Integer id) d = (Obj) vm.call(first, "getDrawable", "(I)" + Drawables.BASE, id);
    else if (vm.isInstance(v[1], "Landroid/graphics/Bitmap;")) d = Drawables.bitmap(vm, (Obj) v[1]);
    else {
      Object resolver = vm.call(first, "getContentResolver", "()Landroid/content/ContentResolver;");
      Object in = vm.call(resolver, "openInputStream", "(Landroid/net/Uri;)Ljava/io/InputStream;", v[1]);
      d = (Obj) vm.callStatic(Drawables.BASE, "createFromStream", "(Ljava/io/InputStream;Ljava/lang/String;)" + Drawables.BASE, in, null);
    }
    Drawables.bounds(vm, d, 0, 0, Math.max(0, Drawables.width(vm, d)), Math.max(0, Drawables.height(vm, d)));
    if (self.fields == null) self.fields = new java.util.HashMap<>();
    self.fields.put("@source", d);
    return d;
  }
}
