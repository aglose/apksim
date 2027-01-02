package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.zip.CRC32;

/** Decoders, encoders and the Bitmap calls apps make. Reference pixels come from libwebp's dwebp. */
public final class BitmapTest {
  private static final String BITMAP = "Landroid/graphics/Bitmap;", CONFIG = "Landroid/graphics/Bitmap$Config;",
      FACTORY = "Landroid/graphics/BitmapFactory;", OPTIONS = "Landroid/graphics/BitmapFactory$Options;";
  private static Vm vm;

  private static void check(boolean ok, String what) { if (!ok) throw new AssertionError(what); }
  private static void same(String what, Object expected, Object got) {
    if (!expected.equals(got)) throw new AssertionError(what + ": expected " + show(expected) + ", got " + show(got));
  }
  private static String show(Object o) { return o instanceof Integer i ? i + " (" + Integer.toHexString(i) + ")" : String.valueOf(o); }
  private static byte[] file(String name) throws IOException { return Files.readAllBytes(Path.of("art/test/images", name)); }
  private static Object constant(String type, String name) { return vm.framework.graphics.constant(type, name); }
  private static int pixel(Object bitmap, int x, int y) { return (int) vm.call(bitmap, "getPixel", "(II)I", x, y); }
  private static Obj bitmap(int w, int h, String config) {
    return (Obj) vm.callStatic(BITMAP, "createBitmap", "(II" + CONFIG + ")" + BITMAP, w, h, constant(CONFIG, config));
  }

  private static long crc(Obj bitmap) {
    int w = (int) vm.call(bitmap, "getWidth", "()I"), h = (int) vm.call(bitmap, "getHeight", "()I");
    int[] all = new int[w * h];
    vm.call(bitmap, "getPixels", "([IIIIIII)V", all, 0, w, 0, 0, w, h);
    CRC32 crc = new CRC32();
    for (int p : all) { crc.update(p >>> 16); crc.update(p >>> 8); crc.update(p); }
    return crc.getValue();
  }

  private static Obj decode(byte[] data, Obj options) {
    return (Obj) vm.callStatic(FACTORY, "decodeByteArray", "([BII" + OPTIONS + ")" + BITMAP, data, 0, data.length, options);
  }

  private static void near(String what, Obj a, Obj b, int tolerance) {
    int w = (int) vm.call(a, "getWidth", "()I"), h = (int) vm.call(a, "getHeight", "()I");
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
      int p = pixel(a, x, y), q = pixel(b, x, y);
      // Straight colors of faint pixels carry no information.
      if (p >>> 24 < 32 && Math.abs((p >>> 24) - (q >>> 24)) <= 1) continue;
      for (int s = 0; s < 32; s += 8) if (Math.abs((p >>> s & 255) - (q >>> s & 255)) > tolerance)
        throw new AssertionError(what + " at " + x + "," + y + ": " + Integer.toHexString(p) + " and " + Integer.toHexString(q));
    }
  }

  private static void formats() throws IOException {
    Obj lossy = decode(file("lossy.webp"), null);
    same("lossy webp pixels", 0x6821d7a6L, crc(lossy));
    check(vm.call(lossy, "hasAlpha", "()Z").equals(0), "alpha in an opaque file");
    Obj png = decode(file("alpha.png"), null), webp = decode(file("alpha.webp"), null);
    check(vm.call(webp, "hasAlpha", "()Z").equals(1), "lost alpha");
    int[] lossless = {0xffff0000, 0xff00ff00, 0xff0000ff};
    Obj first = decode(file("animated.webp"), null);
    for (int i = 0; i < 3; i++) same("first frame " + i, i == 0 ? lossless[0] : 0, pixel(first, 8 * i + 4, 8));
    near("lossless webp", decode(file("lossless.webp"), null), decode(file("lossless.png"), null), 0);
    for (int i = 0; i < 64; i++) same("alpha plane " + i, pixel(png, i, i) >>> 24, pixel(webp, i, i) >>> 24);
    // Every encoder's output reads back.
    for (String format : new String[]{"PNG", "WEBP", "WEBP_LOSSLESS", "JPEG"}) {
      var out = new java.io.ByteArrayOutputStream();
      check(vm.call(lossy, "compress", "(Landroid/graphics/Bitmap$CompressFormat;ILjava/io/OutputStream;)Z",
          constant("Landroid/graphics/Bitmap$CompressFormat;", format), 100, out).equals(1), format);
      near(format, lossy, decode(out.toByteArray(), null), format.equals("JPEG") ? 90 : 0);
    }
    Images.Movie movie = Images.movie(file("animated.webp"));
    same("frames", 3, movie.frames().size());
    byte[] damaged = Arrays.copyOf(file("lossy.webp"), 200);
    decode(damaged, null); // a cut file may show its top part, or nothing, but does not throw
    check(decode(new byte[]{1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13}, null) == null, "decoded noise");
  }

  private static void options() throws IOException {
    Obj options = vm.construct(OPTIONS);
    options.fields.put("inJustDecodeBounds", 1);
    check(decode(file("lossy.webp"), options) == null, "bounds only");
    same("outWidth", 123, options.fields.get("outWidth"));
    same("outHeight", 77, options.fields.get("outHeight"));
    same("outMimeType", "image/webp", options.fields.get("outMimeType"));
    options.fields.put("inJustDecodeBounds", 0);
    options.fields.put("inSampleSize", 4);
    Obj small = decode(file("lossy.webp"), options);
    int sampled = (int) vm.call(small, "getWidth", "()I");
    check(sampled == 30 || sampled == 31, "sampled width " + sampled);
    options.fields.put("inSampleSize", 1);
    options.fields.put("inDensity", 160);
    options.fields.put("inTargetDensity", 320);
    same("scaled width", 246, vm.call(decode(file("lossy.webp"), options), "getWidth", "()I"));
    options.fields.put("inMutable", 1);
    check(vm.call(decode(file("lossy.webp"), options), "isMutable", "()Z").equals(1), "inMutable");
  }

  private static void pixels() {
    Obj b = bitmap(4, 4, "ARGB_8888");
    vm.call(b, "setPixel", "(III)V", 1, 2, 0x80ff0000);
    same("half red", 0x80ff0000, pixel(b, 1, 2));
    vm.call(b, "eraseColor", "(I)V", 0xff102030);
    same("erased", 0xff102030, pixel(b, 3, 3));
    Obj copy = (Obj) vm.call(b, "copy", "(" + CONFIG + "Z)" + BITMAP, constant(CONFIG, "RGB_565"), 0);
    same("565", 0xff102031, pixel(copy, 0, 0));
    try {
      vm.call(copy, "setPixel", "(III)V", 0, 0, 0);
      throw new AssertionError("wrote an immutable bitmap");
    } catch (Vm.Thrown e) { check(e.value instanceof IllegalStateException, String.valueOf(e.value)); }
    int[] block = new int[16];
    for (int i = 0; i < 16; i++) block[i] = 0xff000000 | i * 0x101010;
    vm.call(b, "setPixels", "([IIIIIII)V", block, 0, 4, 0, 0, 4, 4);
    int[] read = new int[8];
    vm.call(b, "getPixels", "([IIIIIII)V", read, 1, 3, 2, 1, 2, 2);
    check(Arrays.equals(read, new int[]{0, block[6], block[7], 0, block[10], block[11], 0, 0}), Arrays.toString(read));
    Obj part = (Obj) vm.callStatic(BITMAP, "createBitmap", "(" + BITMAP + "IIII)" + BITMAP, b, 1, 1, 2, 2);
    same("crop", block[10], pixel(part, 1, 1));
    Obj big = (Obj) vm.callStatic(BITMAP, "createScaledBitmap", "(" + BITMAP + "IIZ)" + BITMAP, b, 8, 8, 0);
    same("nearest", block[5], pixel(big, 3, 3));
    Obj turn = vm.construct("Landroid/graphics/Matrix;");
    vm.call(turn, "postRotate", "(F)V", Gfx.bits(90));
    Obj turned = (Obj) vm.callStatic(BITMAP, "createBitmap", "(" + BITMAP + "IIIILandroid/graphics/Matrix;Z)" + BITMAP, b, 0, 0, 4, 4, turn, 0);
    same("rotated corner", block[12], pixel(turned, 0, 0));
    same("bytes", 64, vm.call(b, "getByteCount", "()I"));
    check(vm.call(b, "sameAs", "(" + BITMAP + ")Z", b).equals(1), "sameAs");
    vm.call(b, "recycle", "()V");
    check(vm.call(b, "isRecycled", "()Z").equals(1), "recycled");
    try {
      pixel(b, 0, 0);
      throw new AssertionError("read a recycled bitmap");
    } catch (Vm.Thrown e) { check(e.value instanceof IllegalStateException, String.valueOf(e.value)); }
  }

  private static Obj canvas(Obj bitmap) {
    return vm.construct("Landroid/graphics/Canvas;", "(" + BITMAP + ")V", bitmap);
  }

  private static Obj color(Obj bitmap, int x) {
    return (Obj) vm.call(bitmap, "getColor", "(II)" + Tones.COLOR, x, 0);
  }

  private static void components(Obj color, float... expected) {
    float[] got = (float[]) vm.call(color, "getComponents", "()[F");
    for (int i = 0; i < expected.length; i++)
      check(Math.abs(got[i] - expected[i]) < .0025f, "expected " + Arrays.toString(expected) + ", got " + Arrays.toString(got));
  }

  private static void precision() {
    Obj rgb = bitmap(2, 1, "RGB_565");
    vm.call(canvas(rgb), "drawColor", "(I)V", 0xff9357d1);
    same("canvas 565", 0xff9455d6, pixel(rgb, 0, 0));
    Obj mask = bitmap(2, 1, "ALPHA_8");
    vm.call(canvas(mask), "drawColor", "(I)V", 0x80ffff00);
    same("mask stores alpha alone", 0x80000000, pixel(mask, 0, 0));

    Obj linear = Tones.space(vm, 3);
    Obj high = (Obj) vm.callStatic(BITMAP, "createBitmap", "(II" + CONFIG + "Z" + Tones.SPACE + ")" + BITMAP,
        2, 1, constant(CONFIG, "RGBA_F16"), 1, linear);
    long packed = (long) vm.callStatic(Tones.COLOR, "pack", "(FFFF" + Tones.SPACE + ")J",
        Gfx.bits(2.5), Gfx.bits(.5), Gfx.bits(-.25), Gfx.bits(1), linear);
    vm.call(high, "eraseColor", "(J)V", packed);
    ByteBuffer raw = ByteBuffer.allocate(16).order(ByteOrder.LITTLE_ENDIAN);
    vm.call(high, "copyPixelsToBuffer", "(Ljava/nio/Buffer;)V", raw);
    same("half words RGBA", 0x3c00b40038004100L, raw.getLong(0));
    raw.putLong(8, 0x3800000034003c00L); // premultiplied (1, .25, 0, .5)
    vm.call(high, "copyPixelsFromBuffer", "(Ljava/nio/Buffer;)V", raw.rewind());
    components(color(high, 1), 2, .5f, 0, .5f);
    Obj copy = (Obj) vm.call(high, "copy", "(" + CONFIG + "Z)" + BITMAP, constant(CONFIG, "RGBA_F16"), 1);
    vm.call(high, "setPixel", "(III)V", 0, 0, 0xff000000);
    components(color(copy, 0), 2.5f, .5f, -.25f, 1);
    Obj crop = (Obj) vm.callStatic(BITMAP, "createBitmap", "(" + BITMAP + "IIII)" + BITMAP, high, 1, 0, 1, 1);
    components(color(crop, 0), 2, .5f, 0, .5f);
    Obj scaled = (Obj) vm.callStatic(BITMAP, "createScaledBitmap", "(" + BITMAP + "IIZ)" + BITMAP, high, 4, 2, 0);
    components(color(scaled, 3), 2, .5f, 0, .5f);
    vm.call(canvas(high), "drawColor", "(J)V", packed);
    components(color(high, 0), 2.5f, .5f, -.25f, 1);
    vm.call(canvas(high), "drawColor", "(I)V", 0x80000000);
    components(color(high, 0), 2.5f * 127 / 255, .5f * 127 / 255, -.25f * 127 / 255, 1);
  }

  private static void spaces() {
    Obj p3 = Tones.space(vm, 7);
    Obj wide = (Obj) vm.callStatic(BITMAP, "createBitmap", "(II" + CONFIG + "Z" + Tones.SPACE + ")" + BITMAP,
        2, 1, constant(CONFIG, "ARGB_8888"), 1, p3);
    for (int space : new int[]{1, 2, 3, 4, 5, 7, 10}) {
      long packed = (long) vm.callStatic(Tones.COLOR, "convert", "(I" + Tones.SPACE + ")J", 0xff336699, Tones.space(vm, space));
      same("space " + space + " round trip", 0xff336699, vm.callStatic(Tones.COLOR, "toArgb", "(J)I", packed));
    }
    Obj red = (Obj) vm.callStatic(Tones.COLOR, "valueOf", "(I)" + Tones.COLOR, 0xffff0000);
    // D65 sRGB red expressed in Display P3. Check independent values on both paths.
    components((Obj) vm.call(red, "convert", "(" + Tones.SPACE + ")" + Tones.COLOR, p3), .91749f, .20029f, .13856f, 1);
    vm.call(canvas(wide), "drawColor", "(I)V", 0xffff0000);
    components(color(wide, 0), .91749f, .20029f, .13856f, 1);
    long green = (long) vm.callStatic(Tones.COLOR, "pack", "(FFFF" + Tones.SPACE + ")J",
        Gfx.bits(0), Gfx.bits(1), Gfx.bits(0), Gfx.bits(1), p3);
    Obj paint = vm.construct("Landroid/graphics/Paint;");
    vm.call(paint, "setColor", "(J)V", green);
    same("packed paint", green, vm.call(paint, "getColorLong", "()J"));
    vm.call(canvas(wide), "drawPaint", "(Landroid/graphics/Paint;)V", paint);
    components(color(wide, 1), 0, 1, 0, 1);
    vm.call(wide, "setPixel", "(III)V", 0, 0, 0xff336699);
    Obj srgb = bitmap(2, 1, "ARGB_8888");
    vm.call(canvas(srgb), "drawBitmap", "(" + BITMAP + "FFLandroid/graphics/Paint;)V", wide, 0, 0, null);
    components(color(srgb, 0), .2f, .4f, .6f, 1);
    same("clipped P3 green", 0xff00ff00, pixel(srgb, 1, 0));
  }

  private static void postProcess() {
    String decoder = "Landroid/graphics/ImageDecoder;", sourceType = "Landroid/graphics/ImageDecoder$Source;",
        listenerType = "Landroid/graphics/ImageDecoder$OnHeaderDecodedListener;", processorType = "Landroid/graphics/PostProcessor;";
    Obj red = bitmap(1, 1, "ARGB_8888"), p3 = Tones.space(vm, 7);
    vm.call(red, "eraseColor", "(I)V", 0xffff0000);
    byte[] png = Images.encode((Bitmaps.Pixels) red.data, "PNG", 100);
    Obj source = (Obj) vm.callStatic(decoder, "createSource", "(Ljava/nio/ByteBuffer;)" + sourceType, ByteBuffer.wrap(png));
    Obj options = vm.construct(OPTIONS);
    options.fields.put("inPreferredColorSpace", p3);
    Obj decoded = decode(png, options);
    components(color(decoded, 0), .91749f, .20029f, .13856f, 1);
    same("preferred space", p3, options.fields.get("outColorSpace"));
    for (int result : new int[]{-1, -3, 0, -2}) {
      Obj processor = vm.allocate(processorType), listener = vm.allocate(listenerType);
      processor.data = new Dynamic.Target() {
        public boolean matches(String key) { return key.startsWith("onPostProcess("); }
        public Object call(Vm vm, String key, Object[] words) { return result; }
      };
      listener.data = new Dynamic.Target() {
        public boolean matches(String key) { return key.startsWith("onHeaderDecoded("); }
        public Object call(Vm vm, String key, Object[] words) {
          vm.call(words[1], "setTargetColorSpace", "(" + Tones.SPACE + ")V", p3);
          vm.call(words[1], "setPostProcessor", "(" + processorType + ")V", processor);
          return null;
        }
      };
      try {
        Obj image = (Obj) vm.callStatic(decoder, "decodeBitmap", "(" + sourceType + listenerType + ")" + BITMAP, source, listener);
        check(result != -2, "accepted PixelFormat.TRANSPARENT");
        same("post-processed alpha " + result, result == -1 ? 0 : 1, vm.call(image, "hasAlpha", "()Z"));
        components(color(image, 0), .91749f, .20029f, .13856f, 1);
      } catch (Vm.Thrown e) {
        if (result != -2 || !(e.value instanceof IllegalArgumentException)) throw e;
      }
    }
  }

  public static void main(String[] args) throws IOException {
    vm = new Vm(java.util.List.of(), "bitmap");
    formats();
    options();
    pixels();
    precision();
    spaces();
    postProcess();
    System.out.println("bitmap checks passed");
  }
}
