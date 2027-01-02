package dev.apksim.art;

import dev.apksim.art.ShaderMath.Kernel;
import dev.apksim.art.ShaderProgram.Op;
import java.awt.geom.Rectangle2D;
import java.util.ArrayList;
import java.util.BitSet;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeSet;

/**
 * Writes the Metal program of one drawing call: coverage, source colors, color filter and blend mode, with the integer
 * arithmetic of Blend and Shading, so that its pictures are the software canvas's. Values go into a uniform list and never
 * into the text, so frames of an animation share one pipeline. AGSL arrives as ShaderCode's operations: a guest's
 * text never reaches Metal's compiler.
 */
final class GpuCode {
  /** A kind of paint that has no Metal version. Its colors are computed in software and handed over as pixels. */
  static final class Unsupported extends Exception {
    Unsupported(String what) { super(what, null, false, false); }
  }

  /** Puts an image's pixels where the GPU can read them: {memory, word offset, words from there to pixel 0,0, words in a row}. */
  interface Images { int[] place(Shading.Image image, Rectangle2D used); }

  static final int HEADER = 16, BUFFERS = 24;
  // The header: the mask's x, y and row length, a premultiplied color, the paint's alpha, the matrix from pixels to the
  // paint, then 1 and the first byte for a mask of bytes instead of words.
  int[] uniforms = new int[64];
  int count = HEADER;
  final List<int[]> buffers = new ArrayList<>(); // {memory, word offset}, bound from 1 on
  private final Images images;
  private final StringBuilder functions = new StringBuilder();
  private final Map<Object, String> named = new IdentityHashMap<>();
  private boolean heavy;

  GpuCode(Images images) { this.images = images; }

  int word(int value) {
    if (count == uniforms.length) uniforms = java.util.Arrays.copyOf(uniforms, 2 * count);
    uniforms[count] = value;
    return count++;
  }
  int word(double value) { return word(Float.floatToRawIntBits((float) value)); }

  static void matrix(int[] to, int at, Mat m) {
    double[] all = m.all();
    for (int i = 0; i < 9; i++) to[at + i] = Float.floatToRawIntBits((float) all[i]);
  }

  /** True when a program is an app's own, whose float arithmetic may be reordered as every GPU driver does. */
  boolean heavy() { return heavy; }

  void mask(int memory, int offset) { bind(memory, offset); }

  private int bind(int memory, int offset) {
    for (int i = 0; i < buffers.size(); i++) if (buffers.get(i)[0] == memory && buffers.get(i)[1] == offset) return i + 1;
    buffers.add(new int[]{memory, offset});
    return buffers.size();
  }

  // ---- the whole program ----

  /** All but the PRELUDE, which is the same everywhere. A mask is bound first. Without a shading the paint has one color. */
  String program(boolean mask, Shading shading, boolean perspective, boolean faded, Blend.Tone tone, Blend mode, Rectangle2D used) throws Unsupported {
    StringBuilder body = new StringBuilder();
    if (mask) body.append("  c = covered(b.b1, u, (at.y - as_type<int>(u[1])) * as_type<int>(u[2]) + at.x - as_type<int>(u[0]));\n  if (c == 0) return under;\n");
    if (shading == null) body.append("  uint4 s = un(as_type<uint>(u[3]));\n");
    else {
      String paint = shading(shading, used);
      body.append("  uint4 s = ").append(paint).append("(").append(perspective ? "bent" : "flat").append("(u + 5, float2(at) + .5), u, b);\n");
    }
    if (faded) body.append("  s = scale(s, as_type<uint>(u[4]));\n");
    if (tone != null) body.append("  s = ").append(tone(tone)).append("(s, u);\n");
    if (mode == Blend.SRC_OVER) body.append("  uint4 p = scale(s, c), o = min(255u, p + scale(d, 255 - p.a));\n");
    else body.append("  uint4 o = mixed<").append(mode.ordinal()).append(">(s, d);\n  if (c != 255) o = mul(o, uint4(c)) + mul(d, uint4(255 - c));\n");
    if (buffers.size() > BUFFERS) throw new Unsupported(buffers.size() + " images in one paint");
    StringBuilder out = new StringBuilder(functions.length() + 2048).append("struct B {");
    if (buffers.isEmpty()) out.append(" int none;");
    for (int i = 1; i <= buffers.size(); i++) out.append(" device const uint *b").append(i).append(";");
    out.append(" };\n").append(functions).append("fragment float4 f(V in [[stage_in]], float4 under [[color(0)]], constant float *u [[buffer(0)]]");
    for (int i = 1; i <= buffers.size(); i++) out.append(", device const uint *b").append(i).append(" [[buffer(").append(i).append(")]]");
    out.append(") {\n  B b = {");
    if (buffers.isEmpty()) out.append("0");
    for (int i = 1; i <= buffers.size(); i++) out.append(i == 1 ? "b1" : ", b" + i);
    return out.append("};\n  int2 at = int2(in.p.xy);\n  uint4 d = uint4(rint(under * 255));\n  uint c = 255;\n")
        .append(body).append("  return float4(o) / 255;\n}\n").toString();
  }

  // ---- paints ----

  private String name(String kind, Object of) {
    String name = kind + named.size();
    named.put(of, name);
    return name;
  }

  /** A function (p, u, b) with a paint's premultiplied color at a point of the coordinates its own matrix maps to. */
  private String shading(Shading s, Rectangle2D used) throws Unsupported {
    String known = named.get(s);
    if (known != null) return known;
    String name;
    if (s instanceof Shading.Image image) name = image(image, used);
    else if (s instanceof Shading.Gradient gradient) name = gradient(gradient);
    else if (s instanceof Shading.Compose compose) {
      String below = child(compose.below, used), above = child(compose.above, used);
      name = name("compose", s);
      function(name).append("return mixed<").append(compose.mode.ordinal()).append(">(").append(above).append("(p, u, b), ")
          .append(below).append("(p, u, b)); }\n");
    } else if (s instanceof Shader shader) name = agsl(shader);
    else throw new Unsupported("paint " + s.getClass().getName());
    return name;
  }

  private StringBuilder function(String name) {
    return functions.append("static uint4 ").append(name).append("(float2 p, constant float *u, thread const B &b) { ");
  }

  /** The same for a paint inside another, whose local matrix comes into play. */
  private String child(Shading s, Rectangle2D used) throws Unsupported {
    if (s.local == null) return shading(s, used);
    Mat inverse = s.local.inverse();
    boolean bent = inverse != null && inverse.perspective();
    String inner = shading(s, used == null || inverse == null || bent ? null : inverse.bounds(used));
    String name = "placed" + functions.length();
    if (inverse == null) { function(name).append("return 0; }\n"); return name; }
    int at = count;
    for (double v : inverse.all()) word(v);
    function(name).append("return ").append(inner).append("(").append(bent ? "bent" : "flat").append("(u + ").append(at).append(", p), u, b); }\n");
    return name;
  }

  private static int tiling(String mode) {
    return switch (mode) { case "REPEAT" -> 1; case "MIRROR" -> 2; case "DECAL" -> 3; default -> 0; };
  }

  private String image(Shading.Image s, Rectangle2D used) {
    int[] at = images.place(s, used);
    int buffer = bind(at[0], at[1]), first = word(at[2]);
    word(at[3]);
    word(s.width);
    word(s.height);
    String name = name("image", s);
    function(name).append("return ").append(s.filter ? "smooth<" : "nearest<").append(tiling(s.tileX)).append(", ").append(tiling(s.tileY))
        .append(">(p, (constant int *) u + ").append(first).append(", b.b").append(buffer).append("); }\n");
    return name;
  }

  private String gradient(Shading.Gradient s) {
    int first = word(s.stops.length);
    for (int i = 0; i < 6; i++) word(i < s.g.length ? s.g[i] : 0);
    for (float stop : s.stops) word(stop);
    for (float[] color : s.colors) for (float c : color) word(c);
    String name = name("gradient", s);
    function(name).append("return gradient<").append(s.kind).append(", ").append(tiling(s.mode)).append(">(p, u + ").append(first).append("); }\n");
    return name;
  }

  private String tone(Blend.Tone tone) throws Unsupported {
    String known = named.get(tone);
    if (known != null) return known;
    String name = name("tone", tone);
    functions.append("static uint4 ").append(name).append("(uint4 s, constant float *u) { ");
    if (tone instanceof Blend.Tint tint) functions.append("return mixed<").append(tint.mode().ordinal()).append(">(un(as_type<uint>(u[")
        .append(word(Blend.premultiply(tint.color()))).append("])), s); }\n");
    else if (tone instanceof Blend.Matrix matrix) {
      int first = count;
      for (int i = 0; i < 20; i++) word(matrix.m()[i]);
      functions.append("return filtered(s, u + ").append(first).append("); }\n");
    } else throw new Unsupported("color filter " + tone.getClass().getSimpleName());
    return name;
  }

  // ---- AGSL ----

  private String agsl(Shader s) throws Unsupported {
    heavy = true;
    ShaderCode code = s.code;
    if (code.in.length != 2) throw new Unsupported("AGSL main without coordinates");
    List<Op> ops = code.pixel;
    if (ops == null) throw new Unsupported("AGSL program that was not kept");
    // The functions of the children come first. What a child is decides the text, not only the values.
    Object[] children = s.inputs();
    String[] calls = new String[children.length];
    BitSet used = new BitSet();
    samples(ops, used);
    for (int i = 0; i < children.length; i++) if (used.get(i)) {
      Object c = children[i];
      if (c instanceof Shading shading) calls[i] = child(shading, null);
      else if (c instanceof Blend.Tone tone) calls[i] = tone(tone);
    }
    float[] state = s.snapshot();
    TreeSet<Integer> read = new TreeSet<>(), written = new TreeSet<>();
    registers(ops, read, written);
    for (int r : code.out) read.add(r);
    for (int r : code.in) written.add(r);
    Map<Integer, String> names = new java.util.HashMap<>();
    StringBuilder body = new StringBuilder(4096);
    for (int r : written) names.put(r, "r" + r);
    for (int r : read) if (!written.contains(r)) {
      Float literal = code.constants[r];
      names.put(r, literal != null ? literal(literal) : "u[" + word(Float.floatToRawIntBits(state[r])) + "]");
    }
    body.append("uint turns = 0;\n  float ");
    boolean first = true;
    for (int r : written) { body.append(first ? "r" : ", r").append(r).append(" = 0"); first = false; }
    body.append(";\n  r").append(code.in[0]).append(" = p.x; r").append(code.in[1]).append(" = p.y;\n");
    write(body, ops, names, children, calls);
    body.append("  return whole(float4(");
    for (int i = 0; i < 4; i++) body.append(i == 0 ? "" : ", ").append(names.get(code.out[i]));
    body.append(")); }\n");
    String name = name("agsl", s);
    function(name).append(body);
    return name;
  }

  private static void samples(List<Op> ops, BitSet children) {
    for (Op op : ops) {
      if (op instanceof ShaderProgram.Sample s) children.set(s.child);
      for (List<Op> b : op.blocks()) samples(b, children);
    }
  }

  private static void registers(List<Op> ops, TreeSet<Integer> read, TreeSet<Integer> written) {
    for (Op op : ops) {
      for (int r : op.reads) read.add(r);
      for (int r : op.writes) written.add(r);
      for (List<Op> b : op.blocks()) registers(b, read, written);
    }
  }

  private static String literal(float v) {
    if (Float.isFinite(v)) return v < 0 || 1 / v < 0 ? "(" + v + "f)" : v + "f";
    return "as_type<float>(0x" + Integer.toHexString(Float.floatToRawIntBits(v)) + "u)";
  }

  private static void write(StringBuilder to, List<Op> ops, Map<Integer, String> names, Object[] children, String[] calls) throws Unsupported {
    for (Op op : ops) {
      if (op instanceof ShaderProgram.Compute c) {
        String a = names.get(op.reads[0]), b = op.reads.length > 1 ? names.get(op.reads[1]) : null;
        to.append("  ").append(names.get(op.writes[0])).append(" = ").append(kernel(c.kernel, a, b)).append(";\n");
      } else if (op instanceof ShaderProgram.Select) {
        to.append("  ").append(names.get(op.writes[0])).append(" = ").append(names.get(op.reads[0])).append(" != 0 ? ")
            .append(names.get(op.reads[1])).append(" : ").append(names.get(op.reads[2])).append(";\n");
      } else if (op instanceof ShaderProgram.Move m) {
        to.append("  ");
        if (m.under >= 0) to.append("if (").append(names.get(m.under)).append(" != 0) ");
        to.append(names.get(op.writes[0])).append(" = ").append(names.get(op.reads[0])).append(";\n");
      } else if (op instanceof ShaderProgram.Sample s) {
        to.append("  ");
        if (s.under >= 0) to.append("if (").append(names.get(s.under)).append(" != 0) ");
        to.append("{ float4 c = float4(");
        Object child = children[s.child];
        if (child instanceof Shading) to.append(calls[s.child]).append("(float2(").append(names.get(op.reads[0])).append(", ")
            .append(s.count > 1 ? names.get(op.reads[1]) : "0").append("), u, b)");
        else {
          String one = color(op, 0, s.count, names), two = color(op, 4, s.count, names);
          if (child == null) to.append(s.count == 2 ? "uint4(0)" : one);
          else if (child instanceof Blend.Tone) to.append(calls[s.child]).append("(").append(one).append(", u)");
          else to.append("mixed<").append(((Blend) child).ordinal()).append(">(").append(one).append(", ").append(two).append(")");
        }
        to.append(") * (1 / 255.f);");
        for (int i = 0; i < 4; i++) to.append(" ").append(names.get(op.writes[i])).append(" = c[").append(i).append("];");
        to.append(" }\n");
      } else if (op instanceof ShaderProgram.Branch) {
        to.append("  if (").append(names.get(op.reads[0])).append(" != 0) {\n");
        write(to, op.blocks().get(0), names, children, calls);
        to.append("  }\n");
      } else if (op instanceof ShaderProgram.Loop l) {
        // One count for all loops of a pixel: a GPU that is kept busy too long freezes the whole Mac's screen.
        String live = names.get(op.reads[0]);
        to.append("  ");
        if (l.post) to.append("if (").append(live).append(" != 0) ");
        to.append("for (; turns < 65536; turns++) {\n");
        if (!l.post) { write(to, op.blocks().get(0), names, children, calls); to.append("  if (").append(live).append(" == 0) break;\n"); }
        write(to, op.blocks().get(1), names, children, calls);
        if (l.post) { write(to, op.blocks().get(0), names, children, calls); to.append("  if (").append(live).append(" == 0) break;\n"); }
        to.append("  }\n");
      } else throw new Unsupported("operation " + op.getClass().getSimpleName());
    }
  }

  private static String color(Op op, int from, int count, Map<Integer, String> names) {
    StringBuilder out = new StringBuilder("whole(float4(");
    for (int i = from; i < from + 4; i++) out.append(i == from ? "" : ", ").append(i < count ? names.get(op.reads[i]) : "0");
    return out.append("))").toString();
  }

  private static String kernel(Kernel k, String a, String b) throws Unsupported {
    return switch (k.name()) {
      case "add" -> a + " + " + b;
      case "sub" -> a + " - " + b;
      case "mul", "and" -> a + " * " + b;
      case "div" -> a + " / " + b;
      case "lt" -> "float(" + a + " < " + b + ")";
      case "le" -> "float(" + a + " <= " + b + ")";
      case "eq" -> "float(" + a + " == " + b + ")";
      case "ne" -> "float(" + a + " != " + b + ")";
      case "min" -> "(" + b + " < " + a + " ? " + b + " : " + a + ")";
      case "max" -> "(" + a + " < " + b + " ? " + b + " : " + a + ")";
      case "step" -> "(" + b + " < " + a + " ? 0.f : 1.f)";
      case "pow", "atan2" -> k.name() + "(" + a + ", " + b + ")";
      case "idiv", "imod", "bitsAnd", "bitsOr", "bitsXor", "left", "right" -> "k_" + k.name() + "(" + a + ", " + b + ")";
      case "not" -> "float(" + a + " == 0)";
      case "truth" -> "float(" + a + " != 0)";
      case "linear", "encoded" -> "k_" + k.name() + "(" + a + ")";
      case "round" -> "rint(" + a + ")";
      case "inversesqrt" -> "(1 / sqrt(" + a + "))";
      case "floor", "trunc", "ceil", "sqrt", "abs", "sin", "cos", "tan", "asin", "acos", "atan", "exp", "exp2", "log", "log2", "sign" ->
          k.name() + "(" + a + ")";
      default -> throw new Unsupported("function " + k.name());
    };
  }

  // ---- what every program shares: Blend, Shading.Image and Shading.Gradient in Metal ----

  static final String PRELUDE = """
      #include <metal_stdlib>
      using namespace metal;
      struct V { float4 p [[position]]; };
      static uint4 un(uint p) { return uint4(p >> 16 & 255, p >> 8 & 255, p & 255, p >> 24); }
      static uint covered(device const uint *m, constant float *u, int i) {
        return as_type<int>(u[14]) == 0 ? m[i] : ((device const uchar *) m)[as_type<int>(u[15]) + i];
      }
      static uint4 mul(uint4 a, uint4 b) { uint4 v = a * b + 128; return (v + (v >> 8)) >> 8; }
      static uint mul(uint a, uint b) { uint v = a * b + 128; return (v + (v >> 8)) >> 8; }
      static uint4 scale(uint4 c, uint a) { return mul(c, uint4(a)); }
      static uint4 add(uint4 s, uint sf, uint4 d, uint df) { return min(255u, mul(s, uint4(sf)) + mul(d, uint4(df))); }
      static uint4 whole(float4 v) { return select(uint4(0), select(uint4(255), uint4(v * 255 + .5f), v < 1), v > 0); }
      static float2 flat(constant float *m, float2 p) { return float2(m[0] * p.x + m[1] * p.y + m[2], m[3] * p.x + m[4] * p.y + m[5]); }
      static float2 bent(constant float *m, float2 p) {
        float w = m[6] * p.x + m[7] * p.y + m[8];
        return flat(m, p) / (abs(w) < 1e-6f ? 1e-6f : w);
      }

      static float lum(float3 c) { return .3f * c.r + .59f * c.g + .11f * c.b; }
      static float sat(float3 c) { return max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b)); }
      static float3 saturation(float3 c, float s) {
        float low = min(c.r, min(c.g, c.b)), range = sat(c);
        return range > 0 ? (c - low) * s / range : float3(0);
      }
      static float3 luminance(float3 c, float a, float target) {
        float3 o = c + (target - lum(c));
        float l = lum(o), low = min(o.r, min(o.g, o.b)), high = max(o.r, max(o.g, o.b));
        if (low < 0 && l > low) o = l + (o - l) * l / (l - low);
        if (high > a && high > l) o = l + (o - l) * (a - l) / (high - l);
        return o;
      }
      template<int M> static float channel(float s, float sa, float d, float da) {
        float rest = s * (1 - da) + d * (1 - sa);
        if (M == SCREEN) return s + d - s * d;
        if (M == MULTIPLY) return rest + s * d;
        if (M == OVERLAY) return rest + (2 * d <= da ? 2 * s * d : sa * da - 2 * (da - d) * (sa - s));
        if (M == HARD_LIGHT) return rest + (2 * s <= sa ? 2 * s * d : sa * da - 2 * (da - d) * (sa - s));
        if (M == DARKEN) return s + d - max(s * da, d * sa);
        if (M == LIGHTEN) return s + d - min(s * da, d * sa);
        if (M == DIFFERENCE) return s + d - 2 * min(s * da, d * sa);
        if (M == EXCLUSION) return s + d - 2 * s * d;
        if (M == COLOR_DODGE) return d == 0 ? s * (1 - da) : s >= sa ? s + d * (1 - sa) : sa * min(da, d * sa / (sa - s)) + rest;
        if (M == COLOR_BURN) return d >= da ? d + s * (1 - da) : s <= 0 ? d * (1 - sa) : sa * (da - min(da, (da - d) * sa / s)) + rest;
        float m = da > 0 ? d / da : 0, s2 = 2 * s;
        if (s2 <= sa) return d * (sa + (s2 - sa) * (1 - m)) + rest;
        float k = 4 * d <= da ? ((16 * m - 12) * m + 3) * m : sqrt(m) - m;
        return d * sa + da * (s2 - sa) * k + rest;
      }
      template<int M> static uint4 mixed(uint4 s, uint4 d) {
        switch (M) {
          case CLEAR: return 0;
          case SRC: return s;
          case DST: return d;
          case SRC_OVER: return add(s, 255, d, 255 - s.a);
          case DST_OVER: return add(s, 255 - d.a, d, 255);
          case SRC_IN: return scale(s, d.a);
          case DST_IN: return scale(d, s.a);
          case SRC_OUT: return scale(s, 255 - d.a);
          case DST_OUT: return scale(d, 255 - s.a);
          case SRC_ATOP: return add(s, d.a, d, 255 - s.a);
          case DST_ATOP: return add(s, 255 - d.a, d, s.a);
          case XOR: return add(s, 255 - d.a, d, 255 - s.a);
          case PLUS: return add(s, 255, d, 255);
          case MODULATE: return mul(s, d);
          default: break;
        }
        float4 sc = float4(s) / 255, dc = float4(d) / 255;
        if (M == HUE || M == SATURATION || M == COLOR || M == LUMINOSITY) {
          float3 ss = sc.rgb * dc.a, dd = dc.rgb * sc.a, m;
          float a = sc.a * dc.a;
          if (M == HUE) m = luminance(saturation(ss, sat(dd)), a, lum(dd));
          else if (M == SATURATION) m = luminance(saturation(dd, sat(ss)), a, lum(dd));
          else if (M == COLOR) m = luminance(ss, a, lum(dd));
          else m = luminance(dd, a, lum(ss));
          int alpha = int(floor(255 * (sc.a + dc.a - a) + .5f));
          return uint4(uint3(clamp(int3(floor(255 * (sc.rgb * (1 - dc.a) + dc.rgb * (1 - sc.a) + m) + .5f)), 0, alpha)), uint(alpha));
        }
        int a = int(s.a + d.a - mul(s.a, d.a));
        int3 o;
        for (int i = 0; i < 3; i++) o[i] = clamp(int(floor(255 * channel<M>(sc[i], sc.a, dc[i], dc.a) + .5f)), 0, a);
        return uint4(uint3(o), uint(a));
      }
      static uint4 premultiplied(uint4 c) { return uint4(mul(c.rgb.rgbr, uint4(c.a)).rgb, c.a); }
      static uint4 filtered(uint4 s, constant float *m) {
        if (all(s == 0) && m[19] <= 0) return 0;
        uint a = s.a;
        float4 c = a == 0 ? float4(0) : float4(float3(min(uint3(255), (s.rgb * 255 + a / 2) / a)), float(a));
        uint4 o;
        for (int i = 0; i < 4; i++) {
          float v = m[i * 5] * c.r + m[i * 5 + 1] * c.g + m[i * 5 + 2] * c.b + m[i * 5 + 3] * c.a + m[i * 5 + 4];
          o[i] = uint(clamp(floor(v + .5f), 0.f, 255.f));
        }
        return premultiplied(o);
      }

      template<int T> static int wrapped(int i, int n) {
        if (T == 1) { int k = i % n; return k < 0 ? k + n : k; }
        if (T == 2) { int k = i % (2 * n); if (k < 0) k += 2 * n; return k < n ? k : 2 * n - 1 - k; }
        if (T == 3) return i < 0 || i >= n ? -1 : i;
        return clamp(i, 0, n - 1);
      }
      // v: the offset of pixel 0,0, the words of a row, width, height
      template<int X, int Y> static uint4 pixel(int x, int y, constant int *v, device const uint *b) {
        x = wrapped<X>(x, v[2]);
        y = wrapped<Y>(y, v[3]);
        return x < 0 || y < 0 ? uint4(0) : un(b[v[0] + y * v[1] + x]);
      }
      static float2 near(float2 p) { return select(clamp(p, -1e8f, 1e8f), float2(0), isnan(p)); }
      template<int X, int Y> static uint4 nearest(float2 p, constant int *v, device const uint *b) {
        int2 i = int2(floor(near(p)));
        return pixel<X, Y>(i.x, i.y, v, b);
      }
      template<int X, int Y> static uint4 smooth(float2 p, constant int *v, device const uint *b) {
        p = near(p) - .5f;
        float2 low = floor(p);
        int2 i = int2(low);
        uint2 f = uint2((p - low) * 256);
        uint4 a = pixel<X, Y>(i.x, i.y, v, b);
        if (all(f == 0)) return a;
        uint4 top = a * (256 - f.x) + pixel<X, Y>(i.x + 1, i.y, v, b) * f.x;
        uint4 low4 = pixel<X, Y>(i.x, i.y + 1, v, b) * (256 - f.x) + pixel<X, Y>(i.x + 1, i.y + 1, v, b) * f.x;
        return (top * (256 - f.y) + low4 * f.y + 32768) >> 16;
      }

      // v: the number of stops, six numbers of the shape, the stops, their colors
      template<int K, int T> static uint4 gradient(float2 p, constant float *v) {
        int n = as_type<int>(v[0]);
        constant float *g = v + 1, *stops = v + 7, *colors = stops + n;
        float t;
        if (K == 0) t = g[2] == 0 && g[3] == 0 ? 1 : (p.x - g[0]) * g[2] + (p.y - g[1]) * g[3];
        else if (K == 1) t = length(p - float2(g[0], g[1])) / g[2];
        else if (K == 2) { t = atan2(p.y - g[1], p.x - g[0]) / (2 * M_PI_F); if (t < 0) t += 1; }
        else {
          float cx = g[3] - g[0], cy = g[4] - g[1], cr = g[5] - g[2], px = p.x - g[0], py = p.y - g[1];
          float a = cx * cx + cy * cy - cr * cr, b = px * cx + py * cy + g[2] * cr, c = px * px + py * py - g[2] * g[2];
          if (abs(a) < 1e-9f) { if (b == 0) return 0; t = c / (2 * b); }
          else {
            float root = b * b - a * c;
            if (root < 0) return 0;
            root = sqrt(root);
            float t1 = (b + root) / a, t2 = (b - root) / a, hi = max(t1, t2), lo = min(t1, t2);
            if (g[2] + hi * cr >= 0) t = hi; else if (g[2] + lo * cr >= 0) t = lo; else return 0;
          }
        }
        if (isnan(t)) return 0;
        if (T == 1) t -= floor(t);
        else if (T == 2) { t -= 2 * floor(t / 2); if (t > 1) t = 2 - t; }
        else if (T == 3) { if (t < 0 || t > 1) return 0; }
        else t = clamp(t, 0.f, 1.f);
        int i = 1;
        while (i < n - 1 && t >= stops[i]) i++;
        float from = stops[i - 1], to = stops[i], k = to <= from ? (t < from ? 0 : 1) : clamp((t - from) / (to - from), 0.f, 1.f);
        constant float *c = colors + 4 * (i - 1);
        float4 one = float4(c[0], c[1], c[2], c[3]), two = float4(c[4], c[5], c[6], c[7]);
        return uint4(one + k * (two - one) + .5f);
      }

      static float k_idiv(float a, float b) { return b == 0 ? 0 : float(int(a) / int(b)); }
      static float k_imod(float a, float b) { return b == 0 ? 0 : float(int(a) % int(b)); }
      static float k_bitsAnd(float a, float b) { return float(int(a) & int(b)); }
      static float k_bitsOr(float a, float b) { return float(int(a) | int(b)); }
      static float k_bitsXor(float a, float b) { return float(int(a) ^ int(b)); }
      static float k_left(float a, float b) { return float(int(a) << (int(b) & 31)); }
      static float k_right(float a, float b) { return float(int(a) >> (int(b) & 31)); }
      static float k_encoded(float v) { float a = abs(v); return copysign(a <= .0031308f ? a * 12.92f : 1.055f * pow(a, 1 / 2.4f) - .055f, v); }
      static float k_linear(float v) { float a = abs(v); return copysign(a <= .04045f ? a / 12.92f : pow((a + .055f) / 1.055f, 2.4f), v); }
      """.replace("struct V {", modes() + "struct V {");

  private static String modes() {
    StringBuilder out = new StringBuilder("enum Mode {");
    for (Blend b : Blend.values()) out.append(' ').append(b).append(" = ").append(b.ordinal()).append(',');
    return out.append(" };\n").toString();
  }

  /** Effects.average on four channels: one thread walks one row, and writes a column. */
  static final String BLUR = """
      #include <metal_stdlib>
      using namespace metal;
      static uint4 un(uint p) { return uint4(p & 255, p >> 8 & 255, p >> 16 & 255, p >> 24); }
      kernel void k(uint y [[thread_position_in_grid]], constant int *v [[buffer(0)]], device const uint *src [[buffer(1)]], device uint *dst [[buffer(2)]]) {
        int w = v[0], from = v[1], to = v[2], r = v[3];
        device const uint *row = src + int(y) * from;
        uint4 sum = 0;
        uint size = uint(2 * r + 1);
        for (int x = -r; x < w; x++) {
          if (x + r < w) sum += un(row[x + r]);
          if (x > r) sum -= un(row[x - r - 1]);
          if (x < 0) continue;
          uint4 o = (sum + uint(r)) / size;
          dst[x * to + int(y)] = o.r | o.g << 8 | o.b << 16 | o.a << 24;
        }
      }
      """;
}
