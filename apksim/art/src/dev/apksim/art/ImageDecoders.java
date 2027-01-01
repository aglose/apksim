package dev.apksim.art;

import static dev.apksim.art.Gfx.illegal;
import dev.apksim.art.Bitmaps.Pixels;
import dev.apksim.art.Vm.Obj;
import java.awt.Rectangle;
import java.io.IOException;
import java.io.InputStream;

/** android.graphics.ImageDecoder. */
final class ImageDecoders {
  private static final String DECODER = "Landroid/graphics/ImageDecoder;", SOURCE = "Landroid/graphics/ImageDecoder$Source;",
      INFO = "Landroid/graphics/ImageDecoder$ImageInfo;", LISTENER = "Landroid/graphics/ImageDecoder$OnHeaderDecodedListener;";

  private interface Bytes { byte[] read() throws IOException; }

  private record Source(Bytes bytes, int density) {}

  private static final class Request {
    byte[] data;
    int width, height, allocator, policy;
    Rectangle crop;
    boolean mutable, straight, mask;
    Object processor, partial, space;
    Pixels image;
    Obj source;
  }

  static Object invoke(Vm vm, String owner, Obj self, String name, String method, Object[] a) {
    if (owner.equals(INFO)) {
      Request r = (Request) self.data;
      return switch (name) {
        case "getSize" -> { yield Gfx.make(vm, "Landroid/util/Size;", "(II)V", r.image.getWidth(), r.image.getHeight()); }
        case "getMimeType" -> Images.mime(r.data);
        case "isAnimated" -> { try { yield Images.movie(r.data) == null ? 0 : 1; } catch (IOException e) { yield 0; } }
        case "getColorSpace" -> Tones.space(vm, 0);
        default -> throw new UnsupportedOperationException(owner + "." + method);
      };
    }
    if (self == null) return made(vm, name, method, a);
    Request r = (Request) self.data;
    switch (name) {
      case "setTargetSize" -> {
        if ((int) a[0] <= 0 || (int) a[1] <= 0) throw illegal("Dimensions must be positive! provided (" + a[0] + ", " + a[1] + ")");
        r.width = (int) a[0];
        r.height = (int) a[1];
      }
      case "setTargetSampleSize" -> {
        int n = (int) a[0];
        if (n < 1) throw illegal("sampleSize must be positive! provided " + n);
        r.width = Math.max(1, r.image.getWidth() / n);
        r.height = Math.max(1, r.image.getHeight() / n);
      }
      case "setAllocator" -> r.allocator = (int) a[0];
      case "getAllocator" -> { return r.allocator; }
      case "setMemorySizePolicy" -> r.policy = (int) a[0];
      case "getMemorySizePolicy" -> { return r.policy; }
      case "setMutableRequired" -> r.mutable = (int) a[0] != 0;
      case "isMutableRequired" -> { return r.mutable ? 1 : 0; }
      case "setUnpremultipliedRequired" -> r.straight = (int) a[0] != 0;
      case "isUnpremultipliedRequired" -> { return r.straight ? 1 : 0; }
      case "setDecodeAsAlphaMaskEnabled" -> r.mask = (int) a[0] != 0;
      case "isDecodeAsAlphaMaskEnabled" -> { return r.mask ? 1 : 0; }
      case "setCrop" -> r.crop = a[0] == null ? null : Geometry.bounds((Obj) a[0]).getBounds();
      case "getCrop" -> { return r.crop == null ? null : Geometry.rect(vm, r.crop.x, r.crop.y, r.crop.x + r.crop.width, r.crop.y + r.crop.height); }
      case "setPostProcessor" -> r.processor = a[0];
      case "getPostProcessor" -> { return r.processor; }
      case "setOnPartialImageListener" -> r.partial = a[0]; // called only for damaged data, which fails outright here
      case "getOnPartialImageListener" -> { return r.partial; }
      case "setTargetColorSpace" -> r.space = a[0];
      case "close" -> {}
      default -> throw new UnsupportedOperationException(owner + "." + method);
    }
    return null;
  }

  private static Object made(Vm vm, String name, String method, Object[] a) {
    switch (name) {
      case "createSource" -> {
        Source source;
        if (a[0] instanceof byte[] b) {
          int at = a.length > 1 ? (int) a[1] : 0, n = a.length > 1 ? (int) a[2] : b.length;
          if ((at | n) < 0 || at + n > b.length) throw new Vm.Thrown(new ArrayIndexOutOfBoundsException());
          source = new Source(() -> java.util.Arrays.copyOfRange(b, at, at + n), Bitmaps.DENSITY);
        } else if (method.startsWith("createSource(Landroid/content/res/Resources;I")) {
          var value = vm.resources.resolve((int) a[1], 0);
          int density = vm.resources.density((int) a[1]);
          source = new Source(() -> {
            InputStream in = value == null || value.type() != 3 ? null : vm.resources.content(value.data());
            if (in == null) throw new java.io.FileNotFoundException("resource 0x" + Integer.toHexString((int) a[1]));
            return in.readAllBytes();
          }, density);
        } else if (method.startsWith("createSource(Landroid/content/res/AssetManager;"))
          source = new Source(() -> read(vm, () -> vm.call(a[0], "open", "(Ljava/lang/String;)Ljava/io/InputStream;", a[1])), Bitmaps.DENSITY);
        else if (method.startsWith("createSource(Landroid/content/ContentResolver;"))
          source = new Source(() -> read(vm, () -> vm.call(a[0], "openInputStream", "(Landroid/net/Uri;)Ljava/io/InputStream;", a[1])), Bitmaps.DENSITY);
        else if (method.startsWith("createSource(Ljava/io/File;"))
          source = new Source(() -> read(vm, () -> Gfx.make(vm, "Ljava/io/FileInputStream;", "(Ljava/io/File;)V", a[0])), Bitmaps.DENSITY);
        else if (method.startsWith("createSource(Ljava/nio/ByteBuffer;")) {
          var buffer = ((java.nio.ByteBuffer) (a[0] instanceof Obj o ? o.data : a[0])).duplicate();
          source = new Source(() -> { var b = buffer.duplicate(); byte[] out = new byte[b.remaining()]; b.get(out); return out; }, Bitmaps.DENSITY);
        } else throw new UnsupportedOperationException(DECODER + "." + method);
        Obj peer = vm.allocate(SOURCE);
        peer.data = source;
        return peer;
      }
      case "isMimeTypeSupported" -> {
        return java.util.Set.of("image/png", "image/jpeg", "image/webp", "image/gif", "image/bmp", "image/x-ms-bmp").contains(a[0]) ? 1 : 0;
      }
      case "decodeBitmap", "decodeDrawable" -> {
        Request r = request(vm, (Obj) a[0], a.length > 1 ? (Obj) a[1] : null);
        if (name.equals("decodeDrawable")) {
          Images.Movie movie;
          try { movie = Images.movie(r.data); } catch (IOException | Images.Bad e) { throw broken(vm, e.getMessage()); }
          if (movie != null) return Drawables.movie(vm, movie, r.width, r.height);
        }
        Obj bitmap = Bitmaps.peer(vm, finish(vm, r));
        return name.equals("decodeBitmap") ? bitmap : Drawables.bitmap(vm, bitmap);
      }
      default -> throw new UnsupportedOperationException(DECODER + "." + method);
    }
  }

  private static byte[] read(Vm vm, java.util.function.Supplier<Object> open) throws IOException {
    try (InputStream in = Bitmaps.stream(vm, open.get())) { return in.readAllBytes(); }
  }

  private static Vm.Thrown broken(Vm vm, String message) { return new Vm.Thrown(new IOException("Failed to create image decoder: " + message)); }

  private static Request request(Vm vm, Obj peer, Obj listener) {
    Source source = (Source) peer.data;
    Request r = new Request();
    r.source = peer;
    try {
      r.data = source.bytes.read();
      Images.Decoded image = Images.decode(r.data);
      if (image == null) throw broken(vm, "unimplemented");
      r.image = upright(image.pixels(), Images.orientation(r.data));
    } catch (IOException | Images.Bad e) {
      throw broken(vm, e.getMessage());
    }
    r.width = r.image.getWidth();
    r.height = r.image.getHeight();
    if (source.density > 0 && source.density != Bitmaps.DENSITY) {
      // A resource of another density decodes at its size on this display.
      r.width = Math.max(1, Math.round(r.width * (float) Bitmaps.DENSITY / source.density));
      r.height = Math.max(1, Math.round(r.height * (float) Bitmaps.DENSITY / source.density));
    }
    if (listener != null) {
      Obj decoder = vm.allocate(DECODER), info = vm.allocate(INFO);
      decoder.data = info.data = r;
      vm.call(listener, "onHeaderDecoded", "(" + DECODER + INFO + SOURCE + ")V", decoder, info, peer);
    }
    return r;
  }

  private static Pixels upright(Pixels p, int orientation) {
    if (orientation < 2 || orientation > 8) return p;
    int w = p.getWidth(), h = p.getHeight();
    boolean turned = orientation > 4;
    Pixels out = new Pixels(turned ? h : w, turned ? w : h).like(p);
    int[] from = Bitmaps.pixels(p), to = Bitmaps.pixels(out);
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
      int u = switch (orientation) { case 2, 3 -> w - 1 - x; case 5, 8 -> y; case 6, 7 -> h - 1 - y; default -> x; };
      int v = switch (orientation) { case 3, 4 -> h - 1 - y; case 5, 6 -> x; case 7, 8 -> w - 1 - x; default -> y; };
      to[v * out.getWidth() + u] = from[y * w + x];
    }
    return out;
  }

  private static Pixels finish(Vm vm, Request r) {
    Pixels p = Bitmaps.scaled(r.image, r.width, r.height, true);
    if (r.crop != null) {
      if (r.crop.isEmpty() || !new Rectangle(0, 0, r.width, r.height).contains(r.crop))
        throw new Vm.Thrown(new IllegalStateException("Subset " + r.crop + " not contained by scaled image bounds"));
      p = Bitmaps.crop(p, r.crop.x, r.crop.y, r.crop.width, r.crop.height);
    }
    p.density = Bitmaps.DENSITY;
    p.premultiplied = !r.straight;
    if (r.mask) p = Bitmaps.convert(p, "ALPHA_8", r.mutable);
    else p.decodedSpace(r.space);
    if (r.processor != null) {
      if (r.straight) throw new Vm.Thrown(new IllegalStateException("Cannot draw to unpremultiplied pixels!"));
      try (GuestCanvas c = new GuestCanvas(GuestCanvas.graphics(p), p.getWidth(), p.getHeight(), null)) {
        int opacity = (int) vm.call(r.processor, "onPostProcess", "(Landroid/graphics/Canvas;)I", c.peer);
        switch (opacity) {
          case -1 -> p.alpha = false; // PixelFormat.OPAQUE
          case -3 -> p.alpha = true;  // TRANSLUCENT
          case 0 -> {}               // UNKNOWN leaves the decoder's alpha type alone
          default -> throw illegal("Invalid return from PostProcessor: " + opacity);
        }
      }
    }
    p.mutable = r.mutable;
    return p;
  }
}
