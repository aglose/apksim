package dev.apksim.art;

import static dev.apksim.art.Gfx.data;
import static dev.apksim.art.Gfx.f;

import dev.apksim.art.Typefaces.Face;
import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.List;

/** android.graphics.fonts and Typeface.CustomFallbackBuilder: fonts from files, grouped into families and typefaces. */
final class Fonts {
  private static final String PACKAGE = "Landroid/graphics/fonts/";
  static final String FONT = PACKAGE + "Font;", FAMILY = PACKAGE + "FontFamily;", STYLE = PACKAGE + "FontStyle;";
  private static final String FONT_BUILDER = PACKAGE + "Font$Builder;", FAMILY_BUILDER = PACKAGE + "FontFamily$Builder;";
  static final String FALLBACK = "Landroid/graphics/Typeface$CustomFallbackBuilder;";
  private static final String AXES = "[Landroid/graphics/fonts/FontVariationAxis;";

  private Fonts() {}

  static boolean handles(String owner) {
    return owner.equals(FALLBACK) || owner.equals(FONT) || owner.equals(FONT_BUILDER) || owner.equals(FAMILY)
        || owner.equals(FAMILY_BUILDER) || owner.equals(STYLE);
  }

  /** A font file with the style it is to be used for. */
  private static final class Source {
    byte[] bytes;
    Object file; // the guest's java.io.File
    int weight = -1, slant = -1, ttc;
    Object[] axes;
    IOException failure;
    Face face;

    Source copy() {
      Source s = new Source();
      s.bytes = bytes; s.file = file; s.weight = weight; s.slant = slant; s.ttc = ttc; s.axes = axes; s.failure = failure; s.face = face;
      return s;
    }
  }

  private static final class Fallback {
    final List<Face> faces = new ArrayList<>();
    final List<List<Face>> custom = new ArrayList<>();
    int weight = 400;
    boolean italic;
    String system = "sans-serif";
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    return switch (owner) {
      case FONT_BUILDER -> builder(vm, method, self, a);
      case FONT -> font(vm, method, self, a);
      case FAMILY, FAMILY_BUILDER -> family(vm, owner, method, self, a);
      case STYLE -> style(method, self, a);
      default -> fallback(vm, method, self, a);
    };
  }

  private static Object builder(Vm vm, String method, Obj self, Object[] a) {
    if (method.startsWith("<init>")) {
      Source s = new Source();
      self.data = s;
      try {
        switch (method) {
          case "<init>(Ljava/nio/ByteBuffer;)V" -> {
            ByteBuffer b = ((ByteBuffer) vm.bridge.toHost(a[0], ByteBuffer.class)).duplicate();
            b.rewind();
            b.get(s.bytes = new byte[b.remaining()]);
          }
          case "<init>(Ljava/io/File;)V", "<init>(Ljava/io/File;Ljava/lang/String;)V" -> {
            s.file = a[0];
            try (InputStream in = vm.storage.contents(a[0])) { s.bytes = in.readAllBytes(); }
          }
          case "<init>(Landroid/content/res/AssetManager;Ljava/lang/String;)V" ->
              s.bytes = read(vm.call(a[0], "open", "(Ljava/lang/String;)Ljava/io/InputStream;", a[1]));
          case "<init>(Landroid/content/res/Resources;I)V" ->
              s.bytes = read(vm.call(a[0], "openRawResource", "(I)Ljava/io/InputStream;", a[1]));
          case "<init>(Landroid/os/ParcelFileDescriptor;)V" -> {
            Obj in = vm.construct("Ljava/io/FileInputStream;", "(Ljava/io/FileDescriptor;)V", vm.call(a[0], "getFileDescriptor", "()Ljava/io/FileDescriptor;"));
            s.bytes = read(in);
          }
          case "<init>(" + FONT + ")V" -> self.data = ((Source) data(a[0])).copy();
          default -> { return Platform.MISSING; }
        }
      } catch (IOException e) { s.failure = e; } // build() reports it
      return null;
    }
    Source s = (Source) self.data;
    switch (method) {
      case "setWeight(I)" + FONT_BUILDER -> { s.weight = (int) a[0]; return self; }
      case "setSlant(I)" + FONT_BUILDER -> { s.slant = (int) a[0]; return self; }
      case "setTtcIndex(I)" + FONT_BUILDER -> { s.ttc = (int) a[0]; return self; }
      case "setFontVariationSettings(" + AXES + ")" + FONT_BUILDER -> { s.axes = (Object[]) a[0]; return self; }
      case "setFontVariationSettings(Ljava/lang/String;)" + FONT_BUILDER -> {
        s.axes = (Object[]) vm.callStatic(Typefaces.AXIS, "fromFontVariationSettings", "(Ljava/lang/String;)" + AXES, a[0]);
        return self;
      }
      case "build()" + FONT -> {
        if (s.failure != null) throw new Vm.Thrown(new IOException("Failed to read font contents", s.failure));
        Source made = s.copy();
        Face read = Typefaces.read(s.bytes, s.ttc);
        if (read == null) throw new Vm.Thrown(new IllegalArgumentException("Failed to parse font file"));
        read = Typefaces.vary(read, s.axes);
        made.face = new Face(read.name(), s.weight < 0 ? read.weight() : s.weight, s.slant < 0 ? read.italic() : s.slant != 0, read.file(), read.fileWeight());
        Obj font = vm.allocate(FONT);
        font.data = made;
        return font;
      }
    }
    return Platform.MISSING;
  }

  private static byte[] read(Object stream) throws IOException {
    try (InputStream in = (InputStream) (stream instanceof Obj o ? o.data : stream)) { return in.readAllBytes(); }
  }

  private static Obj style(Vm vm, int weight, boolean italic) {
    Obj style = vm.allocate(STYLE);
    style.data = List.of(weight, italic ? 1 : 0);
    return style;
  }

  private static Object font(Vm vm, String method, Obj self, Object[] a) {
    Source s = (Source) self.data;
    return switch (method) {
      case "getStyle()" + STYLE -> style(vm, s.face.weight(), s.face.italic());
      case "getTtcIndex()I" -> s.ttc;
      case "getAxes()" + AXES -> s.axes;
      case "getFile()Ljava/io/File;" -> s.file;
      case "getBuffer()Ljava/nio/ByteBuffer;" -> ByteBuffer.wrap(s.bytes).asReadOnlyBuffer();
      case "getSourceIdentifier()I" -> System.identityHashCode(s.bytes);
      case "equals(Ljava/lang/Object;)Z" -> a[0] instanceof Obj o && o.data instanceof Source t && java.util.Arrays.equals(s.bytes, t.bytes) && s.face.equals(t.face) ? 1 : 0;
      case "hashCode()I" -> java.util.Arrays.hashCode(s.bytes) * 31 + s.face.weight();
      default -> Platform.MISSING;
    };
  }

  @SuppressWarnings("unchecked")
  private static Object family(Vm vm, String owner, String method, Obj self, Object[] a) {
    List<Obj> fonts = (List<Obj>) self.data;
    if (owner.equals(FAMILY)) return switch (method) {
      case "getFont(I)" + FONT -> {
        if ((int) a[0] < 0 || (int) a[0] >= fonts.size()) throw new Vm.Thrown(new IndexOutOfBoundsException());
        yield fonts.get((int) a[0]);
      }
      case "getSize()I" -> fonts.size();
      default -> Platform.MISSING;
    };
    switch (method) {
      case "<init>(" + FONT + ")V" -> {
        if (a[0] == null) throw new Vm.Thrown(new NullPointerException("font can not be null"));
        self.data = new ArrayList<>(List.of((Obj) a[0]));
        return null;
      }
      case "addFont(" + FONT + ")" + FAMILY_BUILDER -> {
        if (a[0] == null) throw new Vm.Thrown(new NullPointerException("font can not be null"));
        Face face = ((Source) data(a[0])).face;
        for (Obj other : fonts) {
          Face had = ((Source) other.data).face;
          if (had.weight() == face.weight() && had.italic() == face.italic())
            throw new Vm.Thrown(new IllegalArgumentException("FontStyle { weight=" + face.weight() + ", slant=" + (face.italic() ? 1 : 0) + "} has already been added"));
        }
        fonts.add((Obj) a[0]);
        return self;
      }
      case "build()" + FAMILY -> {
        Obj family = vm.allocate(FAMILY);
        family.data = List.copyOf(fonts);
        return family;
      }
    }
    return Platform.MISSING;
  }

  private static Object style(String method, Obj self, Object[] a) {
    switch (method) {
      case "<init>()V" -> { self.data = List.of(400, 0); return null; }
      case "<init>(II)V" -> {
        if ((int) a[0] < 1 || (int) a[0] > 1000) throw new Vm.Thrown(new IllegalArgumentException("weight value must be [1, 1000]"));
        if ((int) a[1] < 0 || (int) a[1] > 1) throw new Vm.Thrown(new IllegalArgumentException("slant value must be FONT_SLANT_UPRIGHT or FONT_SLANT_UPRIGHT"));
        self.data = List.of(a[0], a[1]);
        return null;
      }
    }
    List<?> style = (List<?>) self.data;
    return switch (method) {
      case "getWeight()I" -> style.get(0);
      case "getSlant()I" -> style.get(1);
      case "equals(Ljava/lang/Object;)Z" -> a[0] instanceof Obj o && style.equals(o.data) ? 1 : 0;
      case "hashCode()I" -> style.hashCode();
      case "toString()Ljava/lang/String;" -> "FontStyle { weight=" + style.get(0) + ", slant=" + style.get(1) + "}";
      default -> Platform.MISSING;
    };
  }

  @SuppressWarnings("unchecked")
  private static List<Face> faces(Object family) {
    return ((List<Obj>) data(family)).stream().map(font -> ((Source) font.data).face).toList();
  }

  private static Object fallback(Vm vm, String method, Obj self, Object[] a) {
    Fallback b = (Fallback) self.data;
    switch (method) {
      case "<init>(" + FAMILY + ")V" -> {
        self.data = b = new Fallback();
        b.faces.addAll(faces(a[0]));
        return null;
      }
      case "getMaxCustomFallbackCount()I" -> { return 64; }
      case "setSystemFallback(Ljava/lang/String;)" + FALLBACK -> { b.system = (String) a[0]; return self; }
      case "setStyle(" + STYLE + ")" + FALLBACK -> {
        List<?> style = (List<?>) data(a[0]);
        b.weight = (int) style.get(0);
        b.italic = (int) style.get(1) != 0;
        return self;
      }
      case "addCustomFallback(" + FAMILY + ")" + FALLBACK -> { b.custom.add(faces(a[0])); return self; }
      case "build()" + Typefaces.TYPE -> {
        // Text that the first family cannot show comes from the next ones, and then from the system.
        List<List<Face>> rest = List.copyOf(b.custom);
        return Typefaces.typeface(vm, Typefaces.pick(List.copyOf(b.faces), rest, b.weight, b.italic));
      }
    }
    return Platform.MISSING;
  }
}
