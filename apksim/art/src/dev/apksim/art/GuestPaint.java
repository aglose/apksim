package dev.apksim.art;

import static dev.apksim.art.Gfx.bits;
import static dev.apksim.art.Gfx.data;
import static dev.apksim.art.Gfx.f;
import dev.apksim.art.GuestCanvas.Ink;
import dev.apksim.art.Vm.Obj;
import java.awt.BasicStroke;
import java.awt.Shape;

/** android.graphics.Paint except for text, which PaintText has. */
final class GuestPaint {
  private static final String[] CAPS = {"BUTT", "ROUND", "SQUARE"}, JOINS = {"MITER", "ROUND", "BEVEL"},
      STYLES = {"FILL", "STROKE", "FILL_AND_STROKE"}, ALIGNS = {"LEFT", "CENTER", "RIGHT"};

  private static int index(String[] names, Object constant) {
    if (constant == null) throw new Vm.Thrown(new NullPointerException());
    for (int i = 0; i < names.length; i++) if (names[i].equals(data(constant))) return i;
    throw new IllegalArgumentException(String.valueOf(data(constant)));
  }

  static Object invoke(Vm vm, String owner, Obj self, String name, String method, Object[] a) {
    Ink ink = self == null ? null : (Ink) self.data;
    switch (name) {
      case "<init>", "set", "reset" -> {
        Ink next = a.length == 1 && a[0] instanceof Obj from ? new Ink((Ink) from.data) : new Ink();
        if (a.length == 1 && a[0] instanceof Integer flags) next.flags(flags | 0x502); // every constructor turns filtering on
        else if (a.length == 0) next.aa = true;
        // TextPaint is reached with either type. A guest subclass may call the constructor on itself.
        self.data = next;
        if (a.length == 1 && a[0] instanceof Obj from) TextLayouts.copyFields(from, self);
        return null;
      }
      case "getFlags" -> { return ink.flags(); }
      case "setFlags" -> ink.flags((int) a[0]);
      case "isAntiAlias" -> { return ink.aa ? 1 : 0; }
      case "setAntiAlias" -> ink.aa = (int) a[0] != 0;
      case "isFilterBitmap" -> { return ink.flag(Ink.FILTER); }
      case "setFilterBitmap" -> ink.flag(Ink.FILTER, a[0]);
      case "isDither" -> { return ink.flag(Ink.DITHER); }
      case "setDither" -> ink.flag(Ink.DITHER, a[0]);
      case "isLinearText" -> { return ink.flag(Ink.LINEAR); }
      case "setLinearText" -> ink.flag(Ink.LINEAR, a[0]);
      case "isSubpixelText" -> { return ink.flag(Ink.SUBPIXEL); }
      case "setSubpixelText" -> ink.flag(Ink.SUBPIXEL, a[0]);
      case "getHinting" -> { return ink.hinting; }
      case "setHinting" -> ink.hinting = (int) a[0];
      case "getColor" -> { return ink.color; }
      case "getColorLong" -> { return ink.packed(); }
      case "setColor" -> {
        ink.wide = a[0] instanceof Long l ? l : 0;
        ink.color = a[0] instanceof Long l ? Tones.argb(l) : (int) a[0];
      }
      case "getAlpha" -> { return ink.color >>> 24; }
      case "setAlpha" -> {
        ink.color = (int) a[0] << 24 | ink.color & 0xffffff;
        if ((ink.wide & 63) != 0) ink.wide = ink.wide & ~(1023L << 6) | Math.round((ink.color >>> 24) * 1023f / 255) << 6;
      }
      case "setARGB" -> {
        ink.wide = 0;
        ink.color = (int) a[0] << 24 | (int) a[1] << 16 | (int) a[2] << 8 | (int) a[3];
      }
      case "getStrokeWidth" -> { return bits(ink.width); }
      case "setStrokeWidth" -> { if (f(a[0]) >= 0) ink.width = f(a[0]); }
      case "getStrokeMiter" -> { return bits(ink.miter); }
      case "setStrokeMiter" -> { if (f(a[0]) >= 0) ink.miter = f(a[0]); }
      case "getShader" -> { return ink.shader; }
      case "setShader" -> { ink.shader = (Obj) a[0]; return a[0]; }
      case "getColorFilter" -> { return ink.colorFilter; }
      case "setColorFilter" -> { ink.colorFilter = (Obj) a[0]; return a[0]; }
      case "getXfermode" -> { return ink.xfer; }
      case "setXfermode" -> { ink.xfer = (Obj) a[0]; ink.blendMode = null; return a[0]; }
      case "getBlendMode" -> { return ink.blendMode; }
      case "setBlendMode" -> { ink.blendMode = (Obj) a[0]; ink.xfer = null; }
      case "getPathEffect" -> { return ink.pathEffect; }
      case "setPathEffect" -> { ink.pathEffect = (Obj) a[0]; return a[0]; }
      case "getMaskFilter" -> { return ink.mask; }
      case "setMaskFilter" -> { ink.mask = (Obj) a[0]; return a[0]; }
      case "getShadowLayerRadius" -> { return bits(ink.shadowRadius); }
      case "getShadowLayerDx" -> { return bits(ink.shadowX); }
      case "getShadowLayerDy" -> { return bits(ink.shadowY); }
      case "getShadowLayerColor" -> { return ink.shadowColor; }
      case "getShadowLayerColorLong" -> { return Tones.pack(ink.shadowColor); }
      case "setShadowLayer" -> {
        ink.shadowRadius = f(a[0]);
        ink.shadowX = f(a[1]);
        ink.shadowY = f(a[2]);
        ink.shadowColor = a[3] instanceof Long l ? Tones.argb(l) : (int) a[3];
      }
      case "clearShadowLayer" -> ink.shadowRadius = 0;
      case "setStyle" -> ink.style = index(STYLES, a[0]);
      case "setStrokeCap" -> ink.cap = index(CAPS, a[0]); // the same numbers as BasicStroke
      case "setStrokeJoin" -> ink.join = index(JOINS, a[0]);
      case "setTextAlign" -> ink.align = index(ALIGNS, a[0]);
      case "getFillPath" -> {
        Shape shape = (Shape) data(a[0]);
        if (ink.pathEffect != null) shape = Paths.effect(shape, ink);
        if (ink.style != 0 && ink.width > 0) {
          Shape line = ink.pathEffect != null && Paths.dashed(ink) ? Paths.dash(shape, ink, ink.width)
              : new BasicStroke(ink.width, ink.cap, ink.join, Math.max(1, ink.miter)).createStrokedShape(shape);
          if (ink.style == 2) {
            var both = new java.awt.geom.Area(shape);
            both.add(new java.awt.geom.Area(line));
            line = both;
          }
          shape = line;
        }
        ((Obj) a[1]).data = new Paths.Trace(shape);
        return ink.style == 1 && ink.width == 0 ? 0 : 1; // false: draw a hairline
      }
      case "getStyle" -> { return vm.framework.graphics.constant("Landroid/graphics/Paint$Style;", STYLES[ink.style]); }
      case "getStrokeCap" -> { return vm.framework.graphics.constant("Landroid/graphics/Paint$Cap;", CAPS[ink.cap]); }
      case "getStrokeJoin" -> { return vm.framework.graphics.constant("Landroid/graphics/Paint$Join;", JOINS[ink.join]); }
      case "getTextAlign" -> { return vm.framework.graphics.constant("Landroid/graphics/Paint$Align;", ALIGNS[ink.align]); }
      default -> { return PaintText.invoke(vm, owner, self, ink, method, a); }
    }
    return null;
  }
}
