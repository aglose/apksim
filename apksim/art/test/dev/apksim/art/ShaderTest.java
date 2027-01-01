package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** AGSL language checks. Every program is evaluated at chosen coordinates and compared with hand-computed colors. */
public final class ShaderTest {
  private static Vm vm;

  private static Obj shader(String source) {
    return Gfx.make(vm, "Landroid/graphics/RuntimeShader;", "(Ljava/lang/String;)V", source);
  }

  private static void expect(String what, Obj shader, double x, double y, int argb) {
    int got = Shading.of(shader).sample(x, y);
    for (int s = 0; s < 32; s += 8) if (Math.abs((got >>> s & 255) - (argb >>> s & 255)) > 1)
      throw new AssertionError(what + " at " + x + "," + y + ": expected " + Integer.toHexString(argb) + ", got " + Integer.toHexString(got));
  }

  /** The body sets r, g and b in 0..1 from p. */
  private static void body(String what, String code, double x, double y, double r, double g, double b) {
    String source = "half4 main(float2 p) { float r = 0, g = 0, b = 0; " + code + " return half4(r, g, b, 1); }";
    if (code.contains("@")) source = code.replace("@", "half4 main(float2 p) { float r = 0, g = 0, b = 0;") + " return half4(r, g, b, 1); }";
    expect(what, shader(source), x, y, 0xff000000 | (int) (r * 255 + .5) << 16 | (int) (g * 255 + .5) << 8 | (int) (b * 255 + .5));
  }

  private static void rejects(String source) {
    try { shader(source); }
    catch (Vm.Thrown e) {
      if (e.value instanceof IllegalArgumentException) return;
      throw e;
    }
    throw new AssertionError("compiled: " + source);
  }

  private static void language() {
    body("if", "if (p.x > 5) { r = 1; } else if (p.x > 2) r = .5; else { g = 1; }", 9, 0, 1, 0, 0);
    body("if", "if (p.x > 5) { r = 1; } else if (p.x > 2) r = .5; else { g = 1; }", 3, 0, .5, 0, 0);
    body("if", "if (p.x > 5) { r = 1; } else if (p.x > 2) r = .5; else { g = 1; }", 1, 0, 0, 1, 0);
    body("ternary", "r = p.x > 5 ? 1. : p.y > 5 ? .25 : 0.; g = !(p.x > 5) && p.y > 5 || false ? 1 : 0;", 1, 9, .25, 1, 0);
    body("for", "for (int i = 0; i < 10; i++) { if (i == 2) continue; if (float(i) >= p.x) break; r += .1; }", 5, 0, .4, 0, 0);
    body("nested loop", "for (int i = 0; i < 3; ++i) for (int k = 0; k <= i; k += 1) { if (k == 2) break; r += .1; } g = r / 2.;", 0, 0, .5, .25, 0);
    body("down", "for (int i = 4; i > 0; i--) r += float(i) * .05;", 0, 0, .5, 0, 0);
    body("early return", "float pick(float x) { if (x < 1.) return .2; for (int i = 0; i < 4; i++) { if (float(i) > x) return .4; } return 1.; }"
        + "@ r = pick(p.x); g = pick(p.y); b = pick(9.);", .5, 2, .2, .4, 1);
    body("arrays", "float a[3]; a[0] = .1; a[1] = .2; a[2] = .3; for (int i = 0; i < 3; i++) { r += a[i]; a[i] = 1.; } g = a[int(p.x)]; "
        + "const float w[2] = float[2](.25, .75); b = w[1];", 1, 0, .6, 1, .75);
    body("matrix", "float2x2 m = float2x2(0, 1, -1, 0); float2 q = m * p; r = q.x == -p.y ? 1. : 0.; g = (p * m).x == p.y ? 1. : 0.;"
        + " mat3 k = mat3(2.); k[1][2] = 5.; b = (k * float3(0, .1, 0)).z;", 3, 4, 1, 1, .5);
    body("matrix product", "mat2 a = mat2(1, 2, 3, 4), c = a * inverse(a); r = c[0][0]; g = c[1].y; b = abs(c[0][1]) + determinant(mat2(1)) / 2.;", 0, 0, 1, 1, .5);
    body("swizzle", "float4 c = float4(.1, .2, .3, .4); c.zx = c.xy; c.a *= 2.; r = c.b; g = c.r; b = c.wzyx.x;", 0, 0, .1, .2, .8);
    body("swap", "float2 v = float2(.25, .75); v = v.yx; r = v.x; g = v.y; v.x += .25; b = v.xxx.z;", 0, 0, .75, .25, 1);
    body("struct", "struct Ray { float3 o; float t; }; Ray make(float t) { Ray r; r.o = float3(t); r.t = t * 2.; return r; }"
        + "@ Ray q = make(.25); q.o.y = 1.; r = q.o.x; g = q.o.y; b = q.t;", 0, 0, .25, 1, .5);
    body("out", "void split(float v, out float a, inout float c) { a = v; c += v; v = 0.; }@ g = .25; split(.5, r, g);", 0, 0, .5, .75, 0);
    body("overload", "float f(float a) { return a; } float f(float2 a) { return a.x + a.y; }@ r = f(.25); g = f(float2(.25, .5));", 0, 0, .25, .75, 0);
    body("integers", "int i = 7 / 2; r = float(i) / 10.; int k = 9 - i * 2; g = float(k) / 10.; b = float(int(p.x)) / 10.;", 4.9, 0, .3, .3, .4);
    body("bool vector", "bool2 m = lessThan(p, float2(5)); r = any(m) ? 1. : 0.; g = all(m) ? 1. : 0.; b = mix(0., 1., m.x);", 1, 9, 1, 0, 1);
    body("builtins", "r = mod(-1., 4.) / 4.; g = saturate(length(float3(2, 3, 6)) / 14.); b = fract(2.75);", 0, 0, .75, .5, .75);
    body("vectors", "float3 c = cross(float3(1,0,0), float3(0,1,0)); r = c.z; g = distance(float2(0), float2(.3, .4)); b = reflect(float2(1, -1), float2(0, 1)).y;", 0, 0, 1, .5, 1);
    body("trig", "r = asin(1.) / radians(180.); g = exp2(-1.); b = inversesqrt(4.);", 0, 0, .5, .5, .5);
    body("constants", "const float TAU = 6.2831853; const int N = 4; uniform float2 size;@ for (int i = 0; i < N; i++) r += cos(TAU) / float(N * 2);", 0, 0, .5, 0, 0);
    body("while", "int n = 0; while (n < 3) { n++; r += .1; } do { r += .1; n--; } while (n > 0);", 0, 0, .6, 0, 0);
    // Pixels of one row take different ways through one program.
    Obj mandel = shader("half4 main(float2 p) { float2 c = float2(p.x / 64. - 1.5, 0), z = float2(0); int n = 0;"
        + "for (int i = 0; i < 20; i++) { z = float2(z.x*z.x - z.y*z.y, 2.*z.x*z.y) + c; if (dot(z, z) > 4.) break; n = i + 1; }"
        + "return half4(half(n) / 20., 0, 0, 1); }");
    int[] row = new int[150];
    Shading.of(mandel).span(.5, 0, 1, 0, row.length, row);
    for (int x = 0; x < row.length; x++) {
      double c = (x + .5) / 64 - 1.5, z = 0;
      int n = 0;
      for (int i = 0; i < 20; i++) { z = z * z + c; if (z * z > 4) break; n = i + 1; }
      if (Math.abs((row[x] >> 16 & 255) - Math.round(n / 20f * 255)) > 1) throw new AssertionError("mandelbrot " + x + ": " + Integer.toHexString(row[x]));
    }
    rejects("half4 main(float2 p) { return half4(missing); }");
    rejects("half4 main(float2 p) { return half4(1) }");
    rejects("float f(float a) { return f(a); } half4 main(float2 p) { return half4(f(1.)); }");
    rejects("half4 main(float2 p) { float2 q = 1.; return half4(1); }");
  }

  private static void inputs() {
    Obj shader = shader("""
        uniform shader content;   // sampled below
        layout(color) uniform half4 tint;
        uniform int count;
        uniform float weights[3];
        uniform float3x3 m;
        half4 main(float2 p) {
          half4 c = content.eval(p + float2(10, 0));
          if (count > 1) c = c * tint;
          c.b = weights[2] + (m * float3(1, 0, 0)).y;
          return c;
        }""");
    Object clamp = vm.framework.graphics.constant("Landroid/graphics/Shader$TileMode;", "CLAMP");
    Obj gradient = Gfx.make(vm, "Landroid/graphics/LinearGradient;", "(FFFFIILandroid/graphics/Shader$TileMode;)V",
        0, 0, Gfx.bits(20), 0, 0xff000000, 0xffffffff, clamp);
    vm.call(shader, "setInputShader", "(Ljava/lang/String;Landroid/graphics/Shader;)V", "content", gradient);
    vm.call(shader, "setColorUniform", "(Ljava/lang/String;I)V", "tint", 0xff8000ff);
    vm.call(shader, "setIntUniform", "(Ljava/lang/String;I)V", "count", 1);
    vm.call(shader, "setFloatUniform", "(Ljava/lang/String;[F)V", "weights", new float[]{0, 0, .25f});
    vm.call(shader, "setFloatUniform", "(Ljava/lang/String;[F)V", "m", new float[]{0, .25f, 0, 0, 0, 0, 0, 0, 0});
    expect("child", shader, 0, 0, 0xff808080);
    vm.call(shader, "setIntUniform", "(Ljava/lang/String;I)V", "count", 2);
    expect("tint", shader, 0, 0, 0xff400080);
    try {
      vm.call(shader, "setFloatUniform", "(Ljava/lang/String;F)V", "nope", 0);
      throw new AssertionError("unknown uniform accepted");
    } catch (Vm.Thrown e) {
      if (!(e.value instanceof IllegalArgumentException)) throw e;
    }
  }

  /** A program of many JVM methods, whose variables cross them, inside loops and after early returns too. */
  private static void large() {
    int steps = 700;
    StringBuilder b = new StringBuilder("uniform float k; half4 main(float2 p) { float r = 0., g = 0.; float2 q = p; for (int n = 0; n < 2; n++) {");
    for (int i = 0; i < steps; i++) {
      if (i == steps / 2) b.append("if (p.y > 5. && n == 1) return half4(r, g, 0, 1);\n");
      b.append("{ float a = q.x * ").append(i % 7).append(".5 + k; if (fract(a) > .3) { r += .0004 * fract(a); if (a > 20.) q.x -= 1.; } else g += .0005; }\n");
    }
    Obj shader = shader(b.append("} return half4(r, g, 0, 1); }").toString());
    vm.call(shader, "setFloatUniform", "(Ljava/lang/String;F)V", "k", Gfx.bits(.25f));
    for (int y = 0; y < 10; y += 9) for (int x = 0; x < 40; x += 13) {
      float r = 0, g = 0, q = x;
      done: for (int n = 0; n < 2; n++) for (int i = 0; i < steps; i++) {
        if (i == steps / 2 && y > 5 && n == 1) break done;
        float a = q * (i % 7 + .5f) + .25f, f = a - (float) Math.floor(a);
        if (f > .3f) { r += .0004f * f; if (a > 20) q -= 1; } else g += .0005f;
      }
      expect("large program", shader, x, y, 0xff000000 | Math.round(Math.min(1, r) * 255) << 16 | Math.round(Math.min(1, g) * 255) << 8);
    }
  }

  private static void arithmetic() {
    java.util.Random random = new java.util.Random(7);
    for (int i = 0; i < 200_000; i++) {
      float x = (float) ((random.nextDouble() - .5) * Math.pow(10, random.nextInt(10)));
      if (Math.abs(ShaderMath.sin(x) - Math.sin(x)) > 1e-7 || Math.abs(ShaderMath.cos(x) - Math.cos(x)) > 1e-7) throw new AssertionError("sine of " + x);
      if (ShaderMath.floor(x) != (float) Math.floor(x) || ShaderMath.ceil(x) != (float) Math.ceil(x)) throw new AssertionError("floor of " + x);
    }
    if (!Float.isNaN(ShaderMath.sin(Float.NaN)) || ShaderMath.floor(1e20f) != 1e20f) throw new AssertionError("not finite");
  }

  /** A glow returns more color than alpha. It adds to what is below and stops at white, one channel never spilling into the next. */
  private static void glow() {
    var image = GuestCanvas.buffer(16, 16);
    int[] below = {0xff808080, 0xfff0f0f0}, want = {0xffff80c0, 0xffff80f8};
    for (int i = 0; i < 2; i++) {
      try (GuestCanvas canvas = new GuestCanvas(GuestCanvas.graphics(image), 16, 16, null)) {
        vm.call(canvas.peer, "drawColor", "(I)V", below[i]);
        Obj paint = vm.construct("Landroid/graphics/Paint;");
        vm.call(paint, "setShader", "(Landroid/graphics/Shader;)Landroid/graphics/Shader;", shader("half4 main(float2 p) { return half4(1, "
            + (i == 0 ? ".25" : ".03") + ", .5, .5); }"));
        vm.call(canvas.peer, "drawRect", "(FFFFLandroid/graphics/Paint;)V", 0, 0, Float.floatToIntBits(16), Float.floatToIntBits(16), paint);
      }
      int got = image.getRGB(8, 8);
      for (int s = 0; s < 32; s += 8) if (Math.abs((got >>> s & 255) - (want[i] >>> s & 255)) > 1)
        throw new AssertionError("glow: expected " + Integer.toHexString(want[i]) + ", got " + Integer.toHexString(got));
    }
  }

  public static void main(String[] args) {
    vm = new Vm(java.util.List.of(), "shader");
    language();
    inputs();
    large();
    arithmetic();
    glow();
    System.out.println("shader checks passed");
  }
}
