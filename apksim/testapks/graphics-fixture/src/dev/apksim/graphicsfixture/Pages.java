package dev.apksim.graphicsfixture;

import android.content.res.Resources;
import android.graphics.*;
import android.graphics.drawable.BitmapDrawable;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;

final class Pages {
  private static final int S = MainActivity.SIZE;

  private static Path star() {
    Path p = new Path();
    for (int i = 0; i < 5; i++) {
      double a = Math.toRadians(-90 + i * 144);
      float x = (float) (60 + 52 * Math.cos(a)), y = (float) (62 + 52 * Math.sin(a));
      if (i == 0) p.moveTo(x, y); else p.lineTo(x, y);
    }
    p.close();
    return p;
  }

  private static Paint stroke(Paint p, float width, int color) {
    p.setStyle(Paint.Style.STROKE);
    p.setStrokeWidth(width);
    p.setColor(color);
    return p;
  }

  static void canvas(MainActivity.Sheet s) {
    s.add("rect", (c, p) -> { p.setColor(0xff3366cc); c.drawRect(10.5f, 20.25f, 100.75f, 90.5f, p); });
    s.add("rect no aa", (c, p) -> { p.setAntiAlias(false); p.setColor(0xff3366cc); c.drawRect(10.5f, 20.25f, 100.75f, 90.5f, p); });
    s.add("round rect", (c, p) -> { p.setColor(0xffcc6633); c.drawRoundRect(10, 20, 110, 90, 24, 12, p); });
    s.add("double round rect", (c, p) -> c.drawDoubleRoundRect(new RectF(8, 8, 112, 112), 30, 30, new RectF(30, 40, 90, 90), 10, 20, p));
    s.add("circle", (c, p) -> { p.setColor(0x8000aa00); c.drawCircle(60, 60, 45.5f, p); c.drawCircle(80, 70, 30, p); });
    s.add("oval stroke", (c, p) -> c.drawOval(12, 30, 108, 90, stroke(p, 7, 0xff884400)));
    s.add("arc wedge", (c, p) -> c.drawArc(10, 10, 110, 110, 30, 250, true, p));
    s.add("arc chord", (c, p) -> c.drawArc(10, 10, 110, 110, 30, 250, false, p));
    s.add("arc stroke", (c, p) -> { stroke(p, 10, 0xff0088aa).setStrokeCap(Paint.Cap.ROUND); c.drawArc(15, 15, 105, 105, 135, 270, false, p); });
    s.add("lines", (c, p) -> { stroke(p, 5, 0xff000000); c.drawLines(new float[]{10, 10, 110, 30, 10, 50, 110, 50, 60, 60, 60, 110}, p); });
    s.add("hairline", (c, p) -> { stroke(p, 0, 0xff000000); c.drawLine(10, 10, 110, 70, p); c.drawLine(10, 100.5f, 110, 100.5f, p); });
    s.add("points", (c, p) -> {
      p.setStrokeWidth(14);
      c.drawPoints(new float[]{20, 20, 60, 20, 100, 20}, p);
      p.setStrokeCap(Paint.Cap.ROUND);
      c.drawPoints(new float[]{20, 60, 60, 60, 100, 60}, p);
      p.setStrokeWidth(0);
      c.drawPoint(60, 90, p);
    });
    s.add("caps", (c, p) -> {
      stroke(p, 16, 0xff223344);
      c.drawLine(25, 25, 95, 25, p);
      p.setStrokeCap(Paint.Cap.ROUND); c.drawLine(25, 60, 95, 60, p);
      p.setStrokeCap(Paint.Cap.SQUARE); c.drawLine(25, 95, 95, 95, p);
    });
    for (Paint.Join join : Paint.Join.values()) s.add("join " + join, (c, p) -> {
      stroke(p, 14, 0xff553366).setStrokeJoin(join);
      Path path = new Path();
      path.moveTo(20, 100); path.lineTo(50, 25); path.lineTo(75, 95); path.lineTo(100, 90);
      c.drawPath(path, p);
    });
    s.add("star winding", (c, p) -> { p.setColor(0xffaa0044); c.drawPath(star(), p); });
    s.add("star even odd", (c, p) -> { p.setColor(0xffaa0044); Path path = star(); path.setFillType(Path.FillType.EVEN_ODD); c.drawPath(path, p); });
    s.add("star inverse", (c, p) -> { p.setColor(0x80aa0044); Path path = star(); path.setFillType(Path.FillType.INVERSE_EVEN_ODD); c.drawPath(path, p); });
    s.add("fill and stroke", (c, p) -> { stroke(p, 8, 0x900000ff).setStyle(Paint.Style.FILL_AND_STROKE); c.drawPath(star(), p); });
    s.add("curves", (c, p) -> {
      Path path = new Path();
      path.moveTo(10, 60); path.quadTo(35, 0, 60, 60); path.cubicTo(80, 130, 90, -10, 110, 60);
      path.rLineTo(0, 40); path.rQuadTo(-50, 20, -100, 0); path.close();
      c.drawPath(path, stroke(p, 3, 0xff006600));
    });
    s.add("arcTo", (c, p) -> {
      Path path = new Path();
      path.moveTo(10, 10); path.arcTo(new RectF(30, 20, 100, 100), -90, 180); path.arcTo(new RectF(30, 40, 80, 100), 90, 90, false); path.close();
      c.drawPath(path, p);
    });
    s.add("conic", (c, p) -> {
      if (android.os.Build.VERSION.SDK_INT < 34) return;
      Path path = new Path();
      path.moveTo(10, 100); path.conicTo(60, 0, 110, 100, 2f); path.rConicTo(-50, -60, -100, 0, .5f);
      c.drawPath(path, p);
    });
    for (Path.Op op : Path.Op.values()) s.add("op " + op, (c, p) -> {
      Path a = new Path(), b = new Path();
      a.addCircle(45, 50, 35, Path.Direction.CW);
      b.addRoundRect(40, 40, 110, 105, 12, 12, Path.Direction.CW);
      a.op(b, op);
      p.setColor(0xff226688);
      c.drawPath(a, p);
    });
    s.add("dash", (c, p) -> { stroke(p, 6, 0xff000000).setPathEffect(new DashPathEffect(new float[]{18, 8, 4, 8}, 5)); c.drawCircle(60, 60, 45, p); });
    s.add("dash caps", (c, p) -> {
      stroke(p, 8, 0xff000000).setPathEffect(new DashPathEffect(new float[]{12, 16}, 0));
      p.setStrokeCap(Paint.Cap.ROUND);
      c.drawRect(15, 15, 105, 105, p);
    });
    s.add("corner effect", (c, p) -> { stroke(p, 5, 0xffaa4400).setPathEffect(new CornerPathEffect(20)); c.drawPath(star(), p); });
    s.add("path dash effect", (c, p) -> {
      Path dot = new Path();
      dot.addRect(0, -4, 8, 4, Path.Direction.CW);
      stroke(p, 5, 0xff0044aa).setPathEffect(new PathDashPathEffect(dot, 16, 0, PathDashPathEffect.Style.ROTATE));
      c.drawCircle(60, 60, 42, p);
    });
    s.add("compose effect", (c, p) -> {
      stroke(p, 5, 0xff0044aa).setPathEffect(new ComposePathEffect(new DashPathEffect(new float[]{10, 6}, 0), new CornerPathEffect(25)));
      c.drawRect(15, 15, 105, 105, p);
    });
    s.add("clip path", (c, p) -> { c.clipPath(star()); p.setColor(0xff008888); c.drawRect(0, 0, S, S, p); });
    s.add("clip out", (c, p) -> { c.clipOutRect(30, 30, 80, 80); c.drawColor(0xffddaa00); });
    s.add("clip out path", (c, p) -> { c.clipOutPath(star()); c.drawColor(0xffddaa00); });
    s.add("nested clip", (c, p) -> { c.clipRect(10, 10, 100, 100); c.rotate(20, 60, 60); c.clipRect(20, 20, 90, 90); c.drawColor(0xff4444aa); });
    s.add("matrix", (c, p) -> {
      Matrix m = new Matrix();
      m.setScale(.7f, .5f); m.postRotate(25); m.postSkew(.3f, 0); m.postTranslate(20, 10);
      c.concat(m); p.setColor(0xff884488); c.drawRect(0, 0, 100, 100, p);
    });
    s.add("perspective", (c, p) -> {
      Matrix m = new Matrix();
      m.setPolyToPoly(new float[]{0, 0, 100, 0, 100, 100, 0, 100}, 0, new float[]{25, 10, 95, 20, 110, 105, 5, 90}, 0, 4);
      c.concat(m); p.setColor(0xff448844); c.drawRect(0, 0, 100, 100, p); p.setColor(0xffffffff); c.drawCircle(50, 50, 30, p);
    });
    s.add("camera", (c, p) -> {
      Camera camera = new Camera(); Matrix m = new Matrix();
      camera.rotateY(40); camera.rotateX(20); camera.getMatrix(m);
      m.preTranslate(-60, -60); m.postTranslate(60, 60);
      c.concat(m); p.setColor(0xff4466aa); c.drawRect(10, 10, 110, 110, p); p.setColor(0xffffcc00); c.drawRect(10, 10, 50, 50, p);
    });
    s.add("layer alpha", (c, p) -> {
      c.saveLayerAlpha(0, 0, S, S, 100);
      p.setColor(0xffff0000); c.drawRect(10, 10, 70, 70, p); p.setColor(0xff0000ff); c.drawRect(40, 40, 110, 110, p);
      c.restore();
    });
    s.add("layer blend", (c, p) -> {
      p.setColor(0xffff8800); c.drawCircle(60, 60, 50, p);
      Paint layer = new Paint(); layer.setBlendMode(BlendMode.MULTIPLY);
      c.saveLayer(null, layer);
      p.setColor(0xff66ccff); c.drawRect(20, 20, 100, 70, p);
      c.restore();
    });
    s.add("vertices", (c, p) -> c.drawVertices(Canvas.VertexMode.TRIANGLES, 6, new float[]{10, 110, 60, 10, 110, 110}, 0, null, 0,
        new int[]{0xffff0000, 0xff00ff00, 0xff0000ff, 0, 0, 0}, 0, null, 0, 0, p));
    s.add("draw color mode", (c, p) -> { c.drawColor(0xff00ff00); c.drawColor(0xffff00ff, PorterDuff.Mode.LIGHTEN); c.drawColor(0x40000000); });
    s.add("path measure", (c, p) -> {
      PathMeasure m = new PathMeasure(star(), false);
      Path out = new Path(); m.getSegment(m.getLength() * .2f, m.getLength() * .65f, out, true);
      c.drawPath(out, stroke(p, 6, 0xff007744));
      float[] at = new float[2], tan = new float[2]; m.getPosTan(m.getLength() * .65f, at, tan);
      p.setStyle(Paint.Style.FILL); c.drawCircle(at[0], at[1], 8, p); c.drawLine(at[0], at[1], at[0] + 25 * tan[0], at[1] + 25 * tan[1], stroke(p, 3, 0xffff0000));
    });
    s.add("path transform", (c, p) -> {
      Path a = star(), b = new Path(); Matrix m = new Matrix(); m.setRotate(36, 60, 60); m.postScale(.5f, .5f, 60, 60);
      a.transform(m, b); c.drawPath(b, p); a.offset(20, 0); c.drawPath(a, stroke(p, 2, 0xffcc0000));
    });
    s.add("get fill path", (c, p) -> { stroke(p, 12, 0xff333333); Path out = new Path(); p.getFillPath(star(), out); p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(1); c.drawPath(out, p); });
    s.add("bounds", (c, p) -> {
      Path path = new Path(); path.moveTo(10, 60); path.cubicTo(30, -40, 90, 160, 110, 60);
      RectF r = new RectF(); path.computeBounds(r, true); c.drawRect(r, stroke(p, 1, 0xff999999)); c.drawPath(path, stroke(p, 3, 0xff000000));
    });
    s.add("region", (c, p) -> {
      Region r = new Region(10, 10, 80, 80); r.op(new Rect(40, 40, 110, 110), Region.Op.XOR);
      p.setColor(0xff663300); c.drawPath(r.getBoundaryPath(), p);
    });
  }

  static void blends(MainActivity.Sheet s) {
    for (BlendMode mode : BlendMode.values()) s.add(mode.name(), (c, p) -> {
      c.saveLayer(null, null);
      p.setColor(0xffe09030); c.drawCircle(45, 45, 38, p);
      p.setColor(0x803050e0); c.drawRect(60, 20, 90, 110, p);
      p.setBlendMode(mode);
      p.setColor(0xff30a0c0); c.drawRect(40, 40, 110, 75, p);
      p.setColor(0x70d02060); c.drawRect(25, 78, 105, 105, p);
      c.restore();
    });
    for (PorterDuff.Mode mode : PorterDuff.Mode.values()) s.add("filter " + mode, (c, p) -> {
      p.setColorFilter(new PorterDuffColorFilter(0xa0309050, mode));
      p.setColor(0xffe09030); c.drawRect(10, 10, 70, 110, p); p.setColor(0x803050e0); c.drawRect(70, 10, 110, 110, p);
    });
  }

  private static Bitmap photo(Resources r) { return ((BitmapDrawable) r.getDrawable(R.drawable.photo, null)).getBitmap(); }

  static void shaders(MainActivity.Sheet s, Resources r) {
    int[] rainbow = {0xffff0000, 0xffffff00, 0xff00ff00, 0xff0000ff};
    for (Shader.TileMode mode : Shader.TileMode.values()) {
      s.add("linear " + mode, (c, p) -> { p.setShader(new LinearGradient(30, 30, 80, 60, rainbow, null, mode)); c.drawPaint(p); });
      s.add("radial " + mode, (c, p) -> { p.setShader(new RadialGradient(60, 60, 30, rainbow, new float[]{0, .2f, .6f, 1}, mode)); c.drawPaint(p); });
      s.add("bitmap " + mode, (c, p) -> {
        BitmapShader shader = new BitmapShader(photo(r), mode, mode);
        Matrix m = new Matrix(); m.setScale(1.2f, 1.2f); m.postTranslate(25, 30); shader.setLocalMatrix(m);
        p.setShader(shader); c.drawRect(0, 0, S, S, p);
      });
    }
    s.add("sweep", (c, p) -> { p.setShader(new SweepGradient(60, 60, rainbow, null)); c.drawCircle(60, 60, 50, p); });
    s.add("sweep stops", (c, p) -> { p.setShader(new SweepGradient(60, 60, rainbow, new float[]{.2f, .4f, .5f, .9f})); c.drawCircle(60, 60, 50, p); });
    s.add("two circles", (c, p) -> { if (android.os.Build.VERSION.SDK_INT >= 31)
      p.setShader(new RadialGradient(40, 40, 10, 70, 70, 50, new long[]{Color.pack(0xffffffff), Color.pack(0xff000088)}, null, Shader.TileMode.CLAMP)); c.drawPaint(p); });
    s.add("alpha gradient", (c, p) -> { p.setColor(0xff008800); c.drawRect(0, 40, S, 80, p); p.setShader(new LinearGradient(0, 0, S, 0, 0xffff0000, 0x000000ff, Shader.TileMode.CLAMP)); c.drawPaint(p); });
    s.add("shader with alpha", (c, p) -> { p.setAlpha(90); p.setShader(new LinearGradient(0, 0, 0, S, 0xffff0000, 0xff0000ff, Shader.TileMode.CLAMP)); c.drawCircle(60, 60, 55, p); });
    s.add("compose shader", (c, p) -> {
      p.setShader(new ComposeShader(new LinearGradient(0, 0, S, 0, 0xffff0000, 0xff0000ff, Shader.TileMode.CLAMP),
          new RadialGradient(60, 60, 55, 0xffffffff, 0x00ffffff, Shader.TileMode.CLAMP), PorterDuff.Mode.DST_IN)); c.drawPaint(p);
    });
    s.add("stroke gradient", (c, p) -> { stroke(p, 16, 0xff000000).setShader(new SweepGradient(60, 60, 0xffff0000, 0xff00ffff)); c.drawCircle(60, 60, 42, p); });
    s.add("color matrix", (c, p) -> { ColorMatrix m = new ColorMatrix(); m.setSaturation(.2f); p.setColorFilter(new ColorMatrixColorFilter(m)); c.drawBitmap(photo(r), null, new Rect(5, 5, 115, 100), p); });
    s.add("hue matrix", (c, p) -> { ColorMatrix m = new ColorMatrix(); m.setRotate(0, 60); ColorMatrix n = new ColorMatrix(); n.setScale(1, .8f, 1.2f, 1); m.postConcat(n); p.setColorFilter(new ColorMatrixColorFilter(m)); c.drawBitmap(photo(r), null, new Rect(5, 5, 115, 100), p); });
    s.add("lighting", (c, p) -> { p.setColorFilter(new LightingColorFilter(0xff8040, 0x002030)); c.drawBitmap(photo(r), null, new Rect(5, 5, 115, 100), p); });
    for (BlurMaskFilter.Blur blur : BlurMaskFilter.Blur.values()) s.add("mask " + blur, (c, p) -> { p.setColor(0xff224488); p.setMaskFilter(new BlurMaskFilter(12, blur)); c.drawRoundRect(30, 30, 90, 90, 10, 10, p); });
    s.add("shadow layer", (c, p) -> { p.setColor(0xffffffff); p.setShadowLayer(10, 6, 8, 0xff000000); c.drawRoundRect(25, 20, 85, 80, 8, 8, p); });
    s.add("runtime shader", (c, p) -> {
      if (android.os.Build.VERSION.SDK_INT < 33) return;
      RuntimeShader shader = new RuntimeShader("uniform float2 size; uniform half4 tone; uniform shader child;\n"
          + "float wave(float x, int n) { float v = 0; for (int i = 1; i <= 4; i++) { if (i > n) break; v += sin(x * float(i)) / float(i); } return v; }\n"
          + "half4 main(float2 p) { float2 uv = p / size; mat2 m = mat2(0.8, -0.6, 0.6, 0.8); float2 q = m * (uv - 0.5);\n"
          + "  float v = wave(q.x * 12.0, 3); half4 col = v > uv.y * 2.0 - 1.0 ? tone : child.eval(p); if (length(uv - 0.5) > 0.45) { col.rgb *= 0.5; } return col; }");
      shader.setFloatUniform("size", S, S);
      shader.setFloatUniform("tone", .1f, .6f, .9f, 1);
      shader.setInputShader("child", new LinearGradient(0, 0, S, S, 0xffffff00, 0xffff0088, Shader.TileMode.CLAMP));
      p.setShader(shader); c.drawPaint(p);
    });
  }

  private static Bitmap paint(int w, int h, Bitmap.Config config) {
    Bitmap b = Bitmap.createBitmap(w, h, config);
    Canvas c = new Canvas(b); Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    p.setShader(new LinearGradient(0, 0, w, h, 0xffff4400, 0xff0044ff, Shader.TileMode.CLAMP)); c.drawCircle(w / 2f, h / 2f, w / 2f, p);
    return b;
  }

  static void bitmaps(MainActivity.Sheet s, Resources r) {
    s.add("plain", (c, p) -> c.drawBitmap(photo(r), 10, 10, null));
    s.add("scaled filtered", (c, p) -> { p.setFilterBitmap(true); c.drawBitmap(photo(r), null, new Rect(0, 10, 120, 100), p); });
    s.add("scaled nearest", (c, p) -> { p.setFilterBitmap(false); c.drawBitmap(photo(r), new Rect(10, 5, 30, 25), new Rect(10, 10, 110, 110), p); });
    s.add("matrix", (c, p) -> { p.setFilterBitmap(true); Matrix m = new Matrix(); m.setRotate(30); m.postScale(2, 2); m.postTranslate(45, 5); c.drawBitmap(photo(r), m, p); });
    s.add("alpha", (c, p) -> { p.setAlpha(100); c.drawBitmap(photo(r), null, new RectF(0, 10, 120, 100), p); });
    for (Bitmap.Config config : new Bitmap.Config[]{Bitmap.Config.ARGB_8888, Bitmap.Config.RGB_565, Bitmap.Config.ALPHA_8, Bitmap.Config.RGBA_F16, Bitmap.Config.ARGB_4444})
      s.add("config " + config, (c, p) -> { p.setColor(0xff009900); c.drawBitmap(paint(100, 100, config), 10, 10, p); });
    s.add("copy and pixels", (c, p) -> {
      Bitmap b = photo(r).copy(Bitmap.Config.ARGB_8888, true);
      for (int x = 0; x < 40; x++) b.setPixel(x, 10, 0xff000000);
      int[] row = new int[400]; b.getPixels(row, 0, 20, 5, 5, 20, 20); for (int i = 0; i < 400; i++) row[i] ^= 0xffffff; b.setPixels(row, 0, 20, 15, 5, 20, 20);
      c.drawBitmap(b, null, new Rect(0, 0, 120, 90), null);
    });
    s.add("scaled bitmap", (c, p) -> c.drawBitmap(Bitmap.createScaledBitmap(photo(r), 100, 75, true), 10, 10, null));
    s.add("shrunk bitmap", (c, p) -> c.drawBitmap(Bitmap.createScaledBitmap(paint(200, 200, Bitmap.Config.ARGB_8888), 60, 60, true), 10, 10, null));
    s.add("sub bitmap", (c, p) -> { Matrix m = new Matrix(); m.setScale(-2, 3); c.drawBitmap(Bitmap.createBitmap(photo(r), 5, 5, 30, 20, m, false), 20, 20, null); });
    for (Bitmap.CompressFormat f : new Bitmap.CompressFormat[]{Bitmap.CompressFormat.PNG, Bitmap.CompressFormat.JPEG, Bitmap.CompressFormat.WEBP_LOSSLESS}) s.add("encode " + f, (c, p) -> {
      ByteArrayOutputStream out = new ByteArrayOutputStream(); paint(100, 100, Bitmap.Config.ARGB_8888).compress(f, 95, out);
      c.drawBitmap(BitmapFactory.decodeStream(new ByteArrayInputStream(out.toByteArray())), 10, 10, null);
    });
    s.add("sample size", (c, p) -> {
      ByteArrayOutputStream out = new ByteArrayOutputStream(); paint(200, 200, Bitmap.Config.ARGB_8888).compress(Bitmap.CompressFormat.PNG, 95, out);
      BitmapFactory.Options o = new BitmapFactory.Options(); o.inSampleSize = 2; c.drawBitmap(BitmapFactory.decodeByteArray(out.toByteArray(), 0, out.size(), o), 10, 10, null);
    });
    s.add("image decoder", (c, p) -> {
      ByteArrayOutputStream out = new ByteArrayOutputStream(); paint(200, 200, Bitmap.Config.ARGB_8888).compress(Bitmap.CompressFormat.PNG, 95, out);
      Bitmap b = ImageDecoder.decodeBitmap(ImageDecoder.createSource(ByteBuffer.wrap(out.toByteArray())), (d, info, src) -> { d.setTargetSize(100, 100); d.setAllocator(ImageDecoder.ALLOCATOR_SOFTWARE); d.setCrop(new Rect(10, 10, 90, 90)); });
      c.drawBitmap(b, 10, 10, null);
    });
    s.add("nine patch", (c, p) -> { Bitmap b = BitmapFactory.decodeResource(r, R.drawable.bubble); new NinePatch(b, b.getNinePatchChunk(), null).draw(c, new Rect(5, 15, 115, 95)); });
    s.add("mesh", (c, p) -> c.drawBitmapMesh(photo(r), 2, 1, new float[]{10, 10, 60, 30, 110, 10, 10, 100, 60, 80, 110, 100}, 0, null, 0, null));
    s.add("extract alpha", (c, p) -> { p.setColor(0xffcc0000); c.drawBitmap(paint(100, 100, Bitmap.Config.ARGB_8888).extractAlpha(), 10, 10, p); });
    s.add("erase", (c, p) -> { Bitmap b = Bitmap.createBitmap(80, 80, Bitmap.Config.ARGB_8888); b.eraseColor(0x80ff00ff); c.drawBitmap(b, 20, 20, null); });
    s.add("bitmap blend", (c, p) -> { p.setBlendMode(BlendMode.MULTIPLY); p.setFilterBitmap(true); c.drawColor(0xff88ccff); c.drawBitmap(photo(r), null, new Rect(0, 10, 120, 100), p); });
    s.add("bitmap shader round", (c, p) -> {
      BitmapShader shader = new BitmapShader(photo(r), Shader.TileMode.CLAMP, Shader.TileMode.CLAMP); Matrix m = new Matrix(); m.setScale(3, 4); shader.setLocalMatrix(m);
      p.setShader(shader); c.drawRoundRect(5, 5, 115, 115, 40, 40, p);
    });
  }

  static void nodes(MainActivity.Sheet s) {
    s.add("render node", (c, p) -> {
      RenderNode n = node(p); n.setAlpha(.6f); n.setRotationZ(20); n.setScaleX(.8f); c.drawRenderNode(n);
    });
    s.add("node 3d", (c, p) -> { RenderNode n = node(p); n.setRotationY(40); n.setCameraDistance(500); c.drawRenderNode(n); });
    s.add("node rotation x", (c, p) -> { RenderNode n = node(p); n.setRotationX(-50); c.drawRenderNode(n); });
    s.add("node clip outline", (c, p) -> { RenderNode n = node(p); Outline o = new Outline(); o.setRoundRect(0, 0, 80, 80, 25); n.setOutline(o); n.setClipToOutline(true); c.drawRenderNode(n); });
    for (int z : new int[]{4, 16, 48}) s.add("node shadow " + z, (c, p) -> { c.enableZ(); RenderNode n = node(p); Outline o = new Outline(); o.setRoundRect(0, 0, 80, 80, 12); o.setAlpha(1); n.setOutline(o); n.setElevation(z); c.drawRenderNode(n); c.disableZ(); });
    s.add("node blur", (c, p) -> { if (android.os.Build.VERSION.SDK_INT < 31) return; RenderNode n = node(p); n.setRenderEffect(RenderEffect.createBlurEffect(10, 10, Shader.TileMode.DECAL)); c.drawRenderNode(n); });
    s.add("node blur clamp", (c, p) -> { if (android.os.Build.VERSION.SDK_INT < 31) return; RenderNode n = node(p); n.setRenderEffect(RenderEffect.createBlurEffect(10, 3, Shader.TileMode.CLAMP)); c.drawRenderNode(n); });
    s.add("node filter effect", (c, p) -> { if (android.os.Build.VERSION.SDK_INT < 31) return; RenderNode n = node(p); ColorMatrix m = new ColorMatrix(); m.setSaturation(0); n.setRenderEffect(RenderEffect.createChainEffect(RenderEffect.createOffsetEffect(10, 5), RenderEffect.createColorFilterEffect(new ColorMatrixColorFilter(m)))); c.drawRenderNode(n); });
    s.add("picture", (c, p) -> { Picture pic = new Picture(); Canvas k = pic.beginRecording(100, 100); p.setColor(0xff774411); k.drawCircle(50, 50, 40, p); pic.endRecording(); c.drawPicture(pic, new Rect(10, 30, 110, 80)); });
  }

  private static RenderNode node(Paint p) {
    RenderNode n = new RenderNode("n");
    n.setPosition(20, 20, 100, 100);
    RecordingCanvas k = n.beginRecording();
    p.setColor(0xff3377bb); k.drawRect(0, 0, 80, 80, p); p.setColor(0xffffcc00); k.drawRect(0, 0, 40, 40, p);
    n.endRecording();
    return n;
  }
}
