package dev.apksim.gpu;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Translates AGSL to Metal Shading Language. The two are close: both are C-like with float2/half4 style
 * types. The trick that keeps this simple is putting the shader's functions inside a struct that holds
 * its uniforms, so functions see uniforms as members, exactly as they see globals in AGSL. The struct is
 * filled from a buffer with the same fields on entry to the fragment function.
 */
final class AgslTranslator {
  /** One uniform and where it lives in the Metal struct. */
  record Field(String name, String type, int offset, int size, boolean isInt) {}

  /**
   * children: the `uniform shader` inputs in declaration order, bound to textures 0, 1, ... (a RenderEffect's
   * layer content is one of these).
   */
  record Program(String msl, Map<String, Field> fields, int uniformBytes, List<String> children) {}

  /** The shader uses something this translator does not handle; it stays on the CPU. */
  static final class Unsupported extends Exception {
    Unsupported(String why) {
      super(why);
    }
  }

  private static final Map<String, String> TYPES = Map.ofEntries(
      Map.entry("half", "float"), Map.entry("half2", "float2"), Map.entry("half3", "float3"), Map.entry("half4", "float4"),
      Map.entry("vec2", "float2"), Map.entry("vec3", "float3"), Map.entry("vec4", "float4"),
      Map.entry("ivec2", "int2"), Map.entry("ivec3", "int3"), Map.entry("ivec4", "int4"),
      Map.entry("bvec2", "bool2"), Map.entry("bvec3", "bool3"), Map.entry("bvec4", "bool4"),
      Map.entry("mat2", "float2x2"), Map.entry("mat3", "float3x3"), Map.entry("mat4", "float4x4"),
      Map.entry("half2x2", "float2x2"), Map.entry("half3x3", "float3x3"), Map.entry("half4x4", "float4x4"),
      Map.entry("main", "agsl_main"), Map.entry("mod", "agsl_mod"));

  // Words that are ordinary identifiers in AGSL but reserved in Metal's C++.
  private static final Set<String> RESERVED = Set.of("this", "class", "template", "new", "delete", "operator", "public", "private",
      "protected", "namespace", "try", "catch", "throw", "auto", "friend", "register", "typename", "union", "using", "virtual",
      "explicit", "mutable", "vertex", "fragment", "kernel", "constant", "device", "thread", "threadgroup", "stage_in", "signed",
      "unsigned", "short", "long", "char", "double", "typedef", "extern", "goto", "sizeof", "static", "alignas", "alignof", "enum",
      "inline", "nullptr", "object", "mesh", "patch", "ray_data", "sampler", "texture");

  private static final String PRELUDE = """
      #include <metal_stdlib>
      using namespace metal;
      template<typename T, typename U> inline T agsl_mod(T x, U y) { return x - T(y) * floor(x / T(y)); }
      inline float atan(float y, float x) { return atan2(y, x); }
      inline float2 atan(float2 y, float2 x) { return atan2(y, x); }
      inline float3 atan(float3 y, float3 x) { return atan2(y, x); }
      inline float radians(float d) { return d * 0.017453292519943295; }
      inline float degrees(float r) { return r * 57.29577951308232; }
      inline float inversesqrt(float x) { return 1.0 / sqrt(x); }
      inline float length(float x) { return abs(x); }
      inline float distance(float a, float b) { return abs(a - b); }
      inline float dot(float a, float b) { return a * b; }
      inline float normalize(float a) { return sign(a); }
      inline float min(float a, int b) { return min(a, float(b)); }
      inline float min(int a, float b) { return min(float(a), b); }
      inline float max(float a, int b) { return max(a, float(b)); }
      inline float max(int a, float b) { return max(float(a), b); }
      inline float pow(float a, int b) { return pow(a, float(b)); }
      inline float clamp(float x, int a, int b) { return clamp(x, float(a), float(b)); }
      inline float clamp(float x, float a, int b) { return clamp(x, a, float(b)); }
      inline float clamp(float x, int a, float b) { return clamp(x, float(a), b); }
      inline float mix(float a, float b, int t) { return mix(a, b, float(t)); }
      inline float mix(int a, float b, float t) { return mix(float(a), b, t); }
      inline float mix(float a, int b, float t) { return mix(a, float(b), t); }
      inline float mix(int a, int b, float t) { return mix(float(a), float(b), t); }
      inline float step(int e, float x) { return step(float(e), x); }
      inline float step(float e, int x) { return step(e, float(x)); }
      inline float smoothstep(int a, int b, float x) { return smoothstep(float(a), float(b), x); }
      inline float smoothstep(float a, int b, float x) { return smoothstep(a, float(b), x); }
      inline float smoothstep(int a, float b, float x) { return smoothstep(float(a), b, x); }
      #define VEC_HELPERS(V) \\
        inline V min(V a, float b) { return min(a, V(b)); } \\
        inline V max(V a, float b) { return max(a, V(b)); } \\
        inline V min(V a, int b) { return min(a, V(float(b))); } \\
        inline V max(V a, int b) { return max(a, V(float(b))); } \\
        inline V clamp(V x, float a, float b) { return clamp(x, V(a), V(b)); } \\
        inline V clamp(V x, int a, int b) { return clamp(x, V(float(a)), V(float(b))); } \\
        inline V clamp(V x, float a, int b) { return clamp(x, V(a), V(float(b))); } \\
        inline V clamp(V x, int a, float b) { return clamp(x, V(float(a)), V(b)); } \\
        inline V mix(V a, V b, float t) { return mix(a, b, V(t)); } \\
        inline V mix(V a, V b, int t) { return mix(a, b, V(float(t))); } \\
        inline V pow(V a, float b) { return pow(a, V(b)); } \\
        inline V step(float e, V x) { return step(V(e), x); } \\
        inline V step(int e, V x) { return step(V(float(e)), x); } \\
        inline V smoothstep(float a, float b, V x) { return smoothstep(V(a), V(b), x); } \\
        inline V smoothstep(int a, int b, V x) { return smoothstep(V(float(a)), V(float(b)), x); } \\
        inline V smoothstep(float a, int b, V x) { return smoothstep(V(a), V(float(b)), x); } \\
        inline V smoothstep(int a, float b, V x) { return smoothstep(V(float(a)), V(b), x); }
      VEC_HELPERS(float2)
      VEC_HELPERS(float3)
      VEC_HELPERS(float4)
      template<typename T> inline auto lessThan(T a, T b) { return a < b; }
      template<typename T> inline auto lessThanEqual(T a, T b) { return a <= b; }
      template<typename T> inline auto greaterThan(T a, T b) { return a > b; }
      template<typename T> inline auto greaterThanEqual(T a, T b) { return a >= b; }
      template<typename T> inline auto equal(T a, T b) { return a == b; }
      template<typename T> inline auto notEqual(T a, T b) { return a != b; }
      inline float4 unpremul(float4 c) { return c.a > 0.0 ? float4(c.rgb / c.a, c.a) : c; }
      // A `uniform shader` input: an image in its own pixels, sampled bilinearly with pixel centres at +0.5. Skia
      // reads a RenderEffect's input transparent outside its bounds (decal); an image BitmapShader set with
      // setInputShader in CLAMP mode repeats its edges (clamp).
      struct AgslChild {
        texture2d<float> t;
        bool clampEdges;
        float4 eval(float2 p) const thread {
          constexpr sampler decal(coord::pixel, filter::linear, address::clamp_to_zero);
          constexpr sampler edges(coord::pixel, filter::linear, address::clamp_to_edge);
          return clampEdges ? t.sample(edges, p) : t.sample(decal, p);
        }
      };
      """;

  private static final Pattern TOKEN = Pattern.compile("[A-Za-z_][A-Za-z_0-9]*");
  private static final Pattern PARAM_QUALIFIER = Pattern.compile("\\b(inout|out)\\s+(const\\s+)?([A-Za-z_][A-Za-z_0-9]*)\\s+([A-Za-z_][A-Za-z_0-9]*)");
  private static final Pattern PARAM_IN = Pattern.compile("([(,]\\s*)in\\s+");
  private static final Pattern PRECISION = Pattern.compile("\\b(lowp|mediump|highp|flat|noperspective)\\b");
  private static final Pattern UNIFORM = Pattern.compile(
      "^(?:layout\\s*\\([^)]*\\)\\s*)?uniform\\s+(?:layout\\s*\\([^)]*\\)\\s*)?([A-Za-z_][A-Za-z_0-9]*)\\s+(.*)$", Pattern.DOTALL);

  private AgslTranslator() {}

  static Program translate(String source) throws Unsupported {
    String src = stripComments(source);
    src = PRECISION.matcher(src).replaceAll("");
    List<String> statements = splitTopLevel(src);
    StringBuilder constants = new StringBuilder();
    StringBuilder structs = new StringBuilder();
    StringBuilder methods = new StringBuilder();
    StringBuilder uniforms = new StringBuilder();
    StringBuilder copies = new StringBuilder();
    StringBuilder childMembers = new StringBuilder();
    StringBuilder textures = new StringBuilder();
    List<String> children = new ArrayList<>();
    Map<String, Field> fields = new HashMap<>();
    int offset = 0;
    boolean hasMain = false;
    for (String raw : statements) {
      String st = raw.trim();
      if (st.isEmpty()) continue;
      if (st.startsWith("#")) throw new Unsupported("preprocessor");
      Matcher u = UNIFORM.matcher(st);
      if (u.matches()) {
        String type = mapTokens(u.group(1));
        if (type.equals("shader")) {
          for (String n : u.group(2).replace(";", "").split(",")) {
            String name = n.trim();
            if (name.contains("[")) throw new Unsupported("shader array");
            int slot = children.size();
            if (slot >= 8) throw new Unsupported("too many input shaders");
            children.add(name);
            childMembers.append("  AgslChild ").append(rename(name)).append(";\n");
            textures.append(", texture2d<float> apksim_child").append(slot).append(" [[texture(").append(slot).append(")]]");
            copies.append("  s.").append(rename(name)).append(".t = apksim_child").append(slot).append(";\n");
            copies.append("  s.").append(rename(name)).append(".clampEdges = (childClamp >> ").append(slot).append(") & 1;\n");
          }
          continue;
        }
        if (type.equals("colorFilter") || type.equals("blender")) {
          throw new Unsupported("input " + type);
        }
        String names = u.group(2).replace(";", "");
        for (String n : names.split(",")) {
          String name = n.trim();
          int count = 1;
          int bracket = name.indexOf('[');
          if (bracket >= 0) {
            count = Integer.parseInt(name.substring(bracket + 1, name.indexOf(']')).trim());
            name = name.substring(0, bracket).trim();
          }
          int[] layout = layoutOf(type);
          offset = align(offset, layout[0]);
          fields.put(name, new Field(name, type, offset, layout[1] * count, type.startsWith("int") || type.startsWith("bool")));
          String member = rename(name);
          uniforms.append("  ").append(type).append(' ').append(member);
          if (count > 1) {
            uniforms.append('[').append(count).append(']');
            copies.append("  for (int i = 0; i < ").append(count).append("; i++) s.").append(member).append("[i] = u.").append(member).append("[i];\n");
          } else {
            copies.append("  s.").append(member).append(" = u.").append(member).append(";\n");
          }
          uniforms.append(";\n");
          offset += layout[1] * count;
        }
      } else if (st.startsWith("const ") && !st.contains("{")) {
        constants.append("constant ").append(mapTokens(st.substring(6))).append('\n');
      } else if (st.startsWith("struct ")) {
        structs.append(mapTokens(st)).append(st.endsWith(";") ? "\n" : ";\n");
      } else if (st.endsWith("}")) {
        String fn = translateParams(st);
        String mapped = mapTokens(fn);
        if (mapped.contains("agsl_main")) hasMain = true;
        methods.append(mapped).append('\n');
      } else if (!st.contains("(") || st.contains("=")) {
        // A non-const global. Metal has no mutable program scope, but struct members behave the same.
        methods.append(mapTokens(st)).append('\n');
      }
      // Anything else is a function prototype: not needed inside a struct.
    }
    if (!hasMain) throw new Unsupported("no main");
    String msl = PRELUDE + constants + structs
        + "struct Uniforms {\n" + uniforms + (fields.isEmpty() ? "  float unused;\n" : "") + "};\n"
        + "struct Shader {\n" + uniforms + childMembers + methods + "};\n"
        + """
        kernel void apksim_kernel(constant Uniforms& u [[buffer(0)]], constant float3* m [[buffer(1)]],
            constant uint& childClamp [[buffer(2)]], device uchar4* apksim_out [[buffer(3)]],
            constant uint2& apksim_size [[buffer(4)]]"""
        + textures + ", uint2 apksim_gid [[thread_position_in_grid]]) {\n"
        + "  if (apksim_gid.x >= apksim_size.x || apksim_gid.y >= apksim_size.y) return;\n"
        + "  Shader s;\n" + copies + """
          float3 p = float3(float(apksim_gid.x) + 0.5, float(apksim_gid.y) + 0.5, 1.0);
          float4 c = float4(s.agsl_main(float2(dot(m[0], p), dot(m[1], p))));
          c = select(saturate(c), float4(0.0), isnan(c));
          apksim_out[apksim_gid.y * apksim_size.x + apksim_gid.x] = uchar4(c.bgra * 255.0 + 0.5);
        }
        """;
    return new Program(msl, fields, offset, List.copyOf(children));
  }

  private static final Map<String, String> CPU_TYPES = Map.ofEntries(
      Map.entry("float", "vfloat"), Map.entry("half", "vfloat"),
      Map.entry("float2", "vfloat2"), Map.entry("half2", "vfloat2"), Map.entry("vec2", "vfloat2"),
      Map.entry("float3", "vfloat3"), Map.entry("half3", "vfloat3"), Map.entry("vec3", "vfloat3"),
      Map.entry("float4", "vfloat4"), Map.entry("half4", "vfloat4"), Map.entry("vec4", "vfloat4"),
      Map.entry("main", "agsl_main"), Map.entry("mod", "agsl_mod"));

  private static final String CPU_PRELUDE = """
      typedef unsigned int uint32_t;
      typedef int int32_t;
      typedef unsigned char uint8_t;
      typedef unsigned long size_t;
      typedef float f4 __attribute__((ext_vector_type(4)));
      typedef int32_t i4 __attribute__((ext_vector_type(4)));
      typedef uint32_t u4 __attribute__((ext_vector_type(4)));

      extern "C" {
        typedef void *dispatch_queue_t;
        dispatch_queue_t dispatch_get_global_queue(long identifier, unsigned long flags);
        void dispatch_apply_f(size_t iterations, dispatch_queue_t queue, void *context, void (*work)(void *, size_t));
        float expf(float);
        float logf(float);
        float powf(float, float);
        float atan2f(float, float);
        float atanf(float);
        float floorf(float);
      }

      static inline f4 vselect(i4 m, f4 a, f4 b) {
        return __builtin_bit_cast(f4, (__builtin_bit_cast(i4, a) & m) | (__builtin_bit_cast(i4, b) & ~m));
      }

      struct vfloat {
        f4 v;
        vfloat() = default;
        vfloat(f4 x) : v(x) {}
        vfloat(float x) : v((f4)x) {}
        vfloat(double x) : v((f4)(float)x) {}
        vfloat(int x) : v((f4)(float)x) {}
        vfloat operator-() const { return -v; }
        vfloat& operator+=(vfloat o) { v += o.v; return *this; }
        vfloat& operator-=(vfloat o) { v -= o.v; return *this; }
        vfloat& operator*=(vfloat o) { v *= o.v; return *this; }
        vfloat& operator/=(vfloat o) { v /= o.v; return *this; }
      };
      static inline vfloat operator+(vfloat a, vfloat b) { return a.v + b.v; }
      static inline vfloat operator-(vfloat a, vfloat b) { return a.v - b.v; }
      static inline vfloat operator*(vfloat a, vfloat b) { return a.v * b.v; }
      static inline vfloat operator/(vfloat a, vfloat b) { return a.v / b.v; }

      struct vfloat2 {
        union {
          struct { vfloat x, y; };
          struct { vfloat r, g; };
        };
        vfloat2() = default;
        vfloat2(vfloat a) : x(a), y(a) {}
        vfloat2(vfloat a, vfloat b) : x(a), y(b) {}
        vfloat2 operator-() const { return {-x, -y}; }
        vfloat2& operator+=(vfloat2 o) { x += o.x; y += o.y; return *this; }
        vfloat2& operator-=(vfloat2 o) { x -= o.x; y -= o.y; return *this; }
        vfloat2& operator*=(vfloat2 o) { x *= o.x; y *= o.y; return *this; }
        vfloat2& operator/=(vfloat2 o) { x /= o.x; y /= o.y; return *this; }
        vfloat2& operator*=(vfloat s) { x *= s; y *= s; return *this; }
        vfloat2& operator/=(vfloat s) { x /= s; y /= s; return *this; }
      };
      static inline vfloat2 operator+(vfloat2 a, vfloat2 b) { return {a.x + b.x, a.y + b.y}; }
      static inline vfloat2 operator-(vfloat2 a, vfloat2 b) { return {a.x - b.x, a.y - b.y}; }
      static inline vfloat2 operator*(vfloat2 a, vfloat2 b) { return {a.x * b.x, a.y * b.y}; }
      static inline vfloat2 operator/(vfloat2 a, vfloat2 b) { return {a.x / b.x, a.y / b.y}; }
      static inline vfloat2 operator+(vfloat2 a, vfloat s) { return {a.x + s, a.y + s}; }
      static inline vfloat2 operator+(vfloat s, vfloat2 a) { return {s + a.x, s + a.y}; }
      static inline vfloat2 operator-(vfloat2 a, vfloat s) { return {a.x - s, a.y - s}; }
      static inline vfloat2 operator-(vfloat s, vfloat2 a) { return {s - a.x, s - a.y}; }
      static inline vfloat2 operator*(vfloat2 a, vfloat s) { return {a.x * s, a.y * s}; }
      static inline vfloat2 operator*(vfloat s, vfloat2 a) { return {s * a.x, s * a.y}; }
      static inline vfloat2 operator/(vfloat2 a, vfloat s) { return {a.x / s, a.y / s}; }
      static inline vfloat2 operator/(vfloat s, vfloat2 a) { return {s / a.x, s / a.y}; }

      struct vfloat3 {
        union {
          struct { vfloat x, y, z; };
          struct { vfloat r, g, b; };
          struct { vfloat2 xy; };
        };
        vfloat3() = default;
        vfloat3(vfloat a) : x(a), y(a), z(a) {}
        vfloat3(vfloat a, vfloat b, vfloat c) : x(a), y(b), z(c) {}
        vfloat3(vfloat2 a, vfloat c) : x(a.x), y(a.y), z(c) {}
        vfloat3(vfloat a, vfloat2 bc) : x(a), y(bc.x), z(bc.y) {}
        vfloat3 operator-() const { return {-x, -y, -z}; }
        vfloat3& operator+=(vfloat3 o) { x += o.x; y += o.y; z += o.z; return *this; }
        vfloat3& operator-=(vfloat3 o) { x -= o.x; y -= o.y; z -= o.z; return *this; }
        vfloat3& operator*=(vfloat3 o) { x *= o.x; y *= o.y; z *= o.z; return *this; }
        vfloat3& operator*=(vfloat s) { x *= s; y *= s; z *= s; return *this; }
      };
      static inline vfloat3 operator+(vfloat3 a, vfloat3 b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
      static inline vfloat3 operator-(vfloat3 a, vfloat3 b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
      static inline vfloat3 operator*(vfloat3 a, vfloat3 b) { return {a.x * b.x, a.y * b.y, a.z * b.z}; }
      static inline vfloat3 operator/(vfloat3 a, vfloat3 b) { return {a.x / b.x, a.y / b.y, a.z / b.z}; }
      static inline vfloat3 operator+(vfloat3 a, vfloat s) { return {a.x + s, a.y + s, a.z + s}; }
      static inline vfloat3 operator+(vfloat s, vfloat3 a) { return {s + a.x, s + a.y, s + a.z}; }
      static inline vfloat3 operator-(vfloat3 a, vfloat s) { return {a.x - s, a.y - s, a.z - s}; }
      static inline vfloat3 operator-(vfloat s, vfloat3 a) { return {s - a.x, s - a.y, s - a.z}; }
      static inline vfloat3 operator*(vfloat3 a, vfloat s) { return {a.x * s, a.y * s, a.z * s}; }
      static inline vfloat3 operator*(vfloat s, vfloat3 a) { return {s * a.x, s * a.y, s * a.z}; }
      static inline vfloat3 operator/(vfloat3 a, vfloat s) { return {a.x / s, a.y / s, a.z / s}; }

      struct vfloat4 {
        union {
          struct { vfloat x, y, z, w; };
          struct { vfloat r, g, b, a; };
          struct { vfloat2 xy, zw; };
          struct { vfloat3 xyz; };
          struct { vfloat3 rgb; };
        };
        vfloat4() = default;
        vfloat4(vfloat s) : x(s), y(s), z(s), w(s) {}
        vfloat4(vfloat a, vfloat b, vfloat c, vfloat d) : x(a), y(b), z(c), w(d) {}
        vfloat4(vfloat3 v, vfloat d) : x(v.x), y(v.y), z(v.z), w(d) {}
        vfloat4(vfloat2 a, vfloat2 b) : x(a.x), y(a.y), z(b.x), w(b.y) {}
        vfloat4(vfloat2 a, vfloat c, vfloat d) : x(a.x), y(a.y), z(c), w(d) {}
        vfloat4 operator-() const { return {-x, -y, -z, -w}; }
      };
      static inline vfloat4 operator+(vfloat4 a, vfloat4 b) { return {a.x + b.x, a.y + b.y, a.z + b.z, a.w + b.w}; }
      static inline vfloat4 operator-(vfloat4 a, vfloat4 b) { return {a.x - b.x, a.y - b.y, a.z - b.z, a.w - b.w}; }
      static inline vfloat4 operator*(vfloat4 a, vfloat4 b) { return {a.x * b.x, a.y * b.y, a.z * b.z, a.w * b.w}; }
      static inline vfloat4 operator/(vfloat4 a, vfloat4 b) { return {a.x / b.x, a.y / b.y, a.z / b.z, a.w / b.w}; }
      static inline vfloat4 operator*(vfloat4 a, vfloat s) { return {a.x * s, a.y * s, a.z * s, a.w * s}; }
      static inline vfloat4 operator*(vfloat s, vfloat4 a) { return {s * a.x, s * a.y, s * a.z, s * a.w}; }
      static inline vfloat4 operator+(vfloat4 a, vfloat s) { return {a.x + s, a.y + s, a.z + s, a.w + s}; }
      static inline vfloat4 operator-(vfloat4 a, vfloat s) { return {a.x - s, a.y - s, a.z - s, a.w - s}; }
      static inline vfloat4 operator/(vfloat4 a, vfloat s) { return {a.x / s, a.y / s, a.z / s, a.w / s}; }

      static inline vfloat floor(vfloat x) { return __builtin_elementwise_floor(x.v); }
      static inline vfloat ceil(vfloat x) { return __builtin_elementwise_ceil(x.v); }
      static inline vfloat fract(vfloat x) { return x.v - __builtin_elementwise_floor(x.v); }
      static inline vfloat abs(vfloat x) { return __builtin_elementwise_abs(x.v); }
      static inline vfloat sqrt(vfloat x) {
        return f4{__builtin_sqrtf(x.v[0]), __builtin_sqrtf(x.v[1]), __builtin_sqrtf(x.v[2]), __builtin_sqrtf(x.v[3])};
      }
      static inline vfloat inversesqrt(vfloat x) { return (f4)1.0f / sqrt(x).v; }
      static inline vfloat min(vfloat a, vfloat b) { return __builtin_elementwise_min(a.v, b.v); }
      static inline vfloat max(vfloat a, vfloat b) { return __builtin_elementwise_max(a.v, b.v); }
      static inline vfloat clamp(vfloat x, vfloat lo, vfloat hi) { return __builtin_elementwise_max(lo.v, __builtin_elementwise_min(hi.v, x.v)); }
      static inline vfloat saturate(vfloat x) { return clamp(x, 0.0f, 1.0f); }
      static inline vfloat mix(vfloat a, vfloat b, vfloat t) { return a.v + (b.v - a.v) * t.v; }
      static inline vfloat step(vfloat e, vfloat x) { return vselect(x.v >= e.v, (f4)1.0f, (f4)0.0f); }
      static inline vfloat smoothstep(vfloat a, vfloat b, vfloat x) {
        vfloat t = saturate((x - a) / (b - a));
        return t * t * (3.0f - 2.0f * t);
      }
      static inline vfloat sign(vfloat x) {
        return vselect(x.v > (f4)0.0f, (f4)1.0f, vselect(x.v < (f4)0.0f, (f4)-1.0f, (f4)0.0f));
      }
      static inline vfloat agsl_mod(vfloat x, vfloat y) { return x - y * floor(x / y); }
      static inline vfloat radians(vfloat d) { return d * 0.017453292519943295f; }
      static inline vfloat degrees(vfloat r) { return r * 57.29577951308232f; }

      // Fast 4-wide NEON sin/cos/exp/log/pow/atan2
      static inline vfloat sin(vfloat x0) {
        f4 z = x0.v * 0.3183098861837907f;
        f4 k = __builtin_elementwise_roundeven(z);
        f4 r = z - k;
        u4 sign = ((u4)__builtin_convertvector(k, i4)) << 31;
        f4 r2 = r * r;
        // Minimax odd polynomial for sin(pi * r) on [-0.5, 0.5], max error < 3e-6.
        f4 p = -0.5924599f;
        p = 2.5488992f + p * r2;
        p = -5.1676178f + p * r2;
        p = 3.1415901f + p * r2;
        f4 res = r * p;
        return __builtin_bit_cast(f4, __builtin_bit_cast(u4, res) ^ sign);
      }
      static inline vfloat cos(vfloat x) { return sin(x + 1.5707963267948966f); }
      static inline vfloat exp(vfloat x0) {
        return f4{expf(x0.v[0]), expf(x0.v[1]), expf(x0.v[2]), expf(x0.v[3])};
      }
      static inline vfloat log(vfloat x0) {
        return f4{logf(x0.v[0]), logf(x0.v[1]), logf(x0.v[2]), logf(x0.v[3])};
      }
      static inline vfloat pow(vfloat a, vfloat b) {
        return f4{powf(a.v[0], b.v[0]), powf(a.v[1], b.v[1]), powf(a.v[2], b.v[2]), powf(a.v[3], b.v[3])};
      }
      static inline vfloat atan(vfloat y, vfloat x) {
        return f4{atan2f(y.v[0], x.v[0]), atan2f(y.v[1], x.v[1]), atan2f(y.v[2], x.v[2]), atan2f(y.v[3], x.v[3])};
      }
      static inline vfloat atan(vfloat x) {
        return f4{atanf(x.v[0]), atanf(x.v[1]), atanf(x.v[2]), atanf(x.v[3])};
      }
      static inline vfloat tan(vfloat x) { return sin(x) / cos(x); }

      static inline vfloat dot(vfloat a, vfloat b) { return a * b; }
      static inline vfloat dot(vfloat2 a, vfloat2 b) { return a.x.v * b.x.v + a.y.v * b.y.v; }
      static inline vfloat dot(vfloat3 a, vfloat3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
      static inline vfloat dot(vfloat4 a, vfloat4 b) { return a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w; }
      static inline vfloat length(vfloat a) { return abs(a); }
      static inline vfloat length(vfloat2 a) { return sqrt(dot(a, a)); }
      static inline vfloat length(vfloat3 a) { return sqrt(dot(a, a)); }
      static inline vfloat length(vfloat4 a) { return sqrt(dot(a, a)); }
      static inline vfloat distance(vfloat a, vfloat b) { return abs(a - b); }
      static inline vfloat distance(vfloat2 a, vfloat2 b) { return length(a - b); }
      static inline vfloat distance(vfloat3 a, vfloat3 b) { return length(a - b); }
      static inline vfloat normalize(vfloat a) { return sign(a); }
      static inline vfloat2 normalize(vfloat2 a) { return a / length(a); }
      static inline vfloat3 normalize(vfloat3 a) { return a / length(a); }

      static inline vfloat2 floor(vfloat2 a) { return {floor(a.x), floor(a.y)}; }
      static inline vfloat2 fract(vfloat2 a) { return {fract(a.x), fract(a.y)}; }
      static inline vfloat2 abs(vfloat2 a) { return {abs(a.x), abs(a.y)}; }
      static inline vfloat2 sin(vfloat2 a) { return {sin(a.x), sin(a.y)}; }
      static inline vfloat2 cos(vfloat2 a) { return {cos(a.x), cos(a.y)}; }
      static inline vfloat2 min(vfloat2 a, vfloat2 b) { return {min(a.x, b.x), min(a.y, b.y)}; }
      static inline vfloat2 max(vfloat2 a, vfloat2 b) { return {max(a.x, b.x), max(a.y, b.y)}; }
      static inline vfloat2 clamp(vfloat2 x, vfloat2 lo, vfloat2 hi) { return {clamp(x.x, lo.x, hi.x), clamp(x.y, lo.y, hi.y)}; }
      static inline vfloat2 mix(vfloat2 a, vfloat2 b, vfloat t) { return {mix(a.x, b.x, t), mix(a.y, b.y, t)}; }
      static inline vfloat2 mix(vfloat2 a, vfloat2 b, vfloat2 t) { return {mix(a.x, b.x, t.x), mix(a.y, b.y, t.y)}; }
      static inline vfloat2 agsl_mod(vfloat2 a, vfloat2 b) { return {agsl_mod(a.x, b.x), agsl_mod(a.y, b.y)}; }

      static inline vfloat3 floor(vfloat3 a) { return {floor(a.x), floor(a.y), floor(a.z)}; }
      static inline vfloat3 fract(vfloat3 a) { return {fract(a.x), fract(a.y), fract(a.z)}; }
      static inline vfloat3 abs(vfloat3 a) { return {abs(a.x), abs(a.y), abs(a.z)}; }
      static inline vfloat3 min(vfloat3 a, vfloat3 b) { return {min(a.x, b.x), min(a.y, b.y), min(a.z, b.z)}; }
      static inline vfloat3 max(vfloat3 a, vfloat3 b) { return {max(a.x, b.x), max(a.y, b.y), max(a.z, b.z)}; }
      static inline vfloat3 clamp(vfloat3 x, vfloat3 lo, vfloat3 hi) { return {clamp(x.x, lo.x, hi.x), clamp(x.y, lo.y, hi.y), clamp(x.z, lo.z, hi.z)}; }
      static inline vfloat3 mix(vfloat3 a, vfloat3 b, vfloat t) { return {mix(a.x, b.x, t), mix(a.y, b.y, t), mix(a.z, b.z, t)}; }
      static inline vfloat3 mix(vfloat3 a, vfloat3 b, vfloat3 t) { return {mix(a.x, b.x, t.x), mix(a.y, b.y, t.y), mix(a.z, b.z, t.z)}; }
      static inline vfloat3 pow(vfloat3 a, vfloat b) { return {pow(a.x, b), pow(a.y, b), pow(a.z, b)}; }

      static inline vfloat4 min(vfloat4 a, vfloat4 b) { return {min(a.x, b.x), min(a.y, b.y), min(a.z, b.z), min(a.w, b.w)}; }
      static inline vfloat4 max(vfloat4 a, vfloat4 b) { return {max(a.x, b.x), max(a.y, b.y), max(a.z, b.z), max(a.w, b.w)}; }
      static inline vfloat4 clamp(vfloat4 x, vfloat4 lo, vfloat4 hi) { return {clamp(x.x, lo.x, hi.x), clamp(x.y, lo.y, hi.y), clamp(x.z, lo.z, hi.z), clamp(x.w, lo.w, hi.w)}; }
      static inline vfloat4 mix(vfloat4 a, vfloat4 b, vfloat t) { return {mix(a.x, b.x, t), mix(a.y, b.y, t), mix(a.z, b.z, t), mix(a.w, b.w, t)}; }
      static inline vfloat4 mix(vfloat4 a, vfloat4 b, vfloat4 t) { return {mix(a.x, b.x, t.x), mix(a.y, b.y, t.y), mix(a.z, b.z, t.z), mix(a.w, b.w, t.w)}; }
      static inline vfloat4 unpremul(vfloat4 c) {
        f4 inv = vselect(c.a.v > (f4)0.0f, (f4)1.0f / c.a.v, (f4)1.0f);
        return {c.r.v * inv, c.g.v * inv, c.b.v * inv, c.a};
      }

      struct alignas(8) ufloat2 { float x, y; };
      struct alignas(16) ufloat3 { float x, y, z, _p; };
      struct alignas(16) ufloat4 { float x, y, z, w; };
      struct alignas(8) uint2_u { int x, y; };
      struct alignas(16) uint3_u { int x, y, z, _p; };
      struct alignas(16) uint4_u { int x, y, z, w; };

      struct ApksimCpuInput {
        const uint8_t *pixels;
        int w;
        int h;
        int stride;
      };

      struct AgslChild {
        const uint8_t *pixels;
        int w, h, stride;
        bool clampEdges;

        static inline void fetch(const uint8_t *px, int w, int h, int stride, int ix, int iy, bool clampE, float out[4]) {
          if (clampE) {
            if (ix < 0) ix = 0; else if (ix >= w) ix = w - 1;
            if (iy < 0) iy = 0; else if (iy >= h) iy = h - 1;
          } else if (ix < 0 || ix >= w || iy < 0 || iy >= h) {
            out[0] = out[1] = out[2] = out[3] = 0.0f;
            return;
          }
          const uint8_t *p = px + (size_t)iy * (size_t)stride + (size_t)ix * 4;
          // Input pixels are BGRA premultiplied (as Skia rasterizes on macOS).
          const float s = 1.0f / 255.0f;
          out[0] = p[2] * s; out[1] = p[1] * s; out[2] = p[0] * s; out[3] = p[3] * s;
        }

        vfloat4 eval(vfloat2 pt) const {
          if (!pixels || w <= 0 || h <= 0) return vfloat4(0.0f);
          float rr[4], gg[4], bb[4], aa[4];
          for (int k = 0; k < 4; k++) {
            float sx = pt.x.v[k] - 0.5f, sy = pt.y.v[k] - 0.5f;
            float fx = floorf(sx), fy = floorf(sy);
            float wx = sx - fx, wy = sy - fy;
            int x0 = (int)fx, y0 = (int)fy;
            float c00[4], c10[4], c01[4], c11[4];
            fetch(pixels, w, h, stride, x0, y0, clampEdges, c00);
            fetch(pixels, w, h, stride, x0 + 1, y0, clampEdges, c10);
            fetch(pixels, w, h, stride, x0, y0 + 1, clampEdges, c01);
            fetch(pixels, w, h, stride, x0 + 1, y0 + 1, clampEdges, c11);
            float w00 = (1.0f - wx) * (1.0f - wy), w10 = wx * (1.0f - wy);
            float w01 = (1.0f - wx) * wy, w11 = wx * wy;
            rr[k] = c00[0] * w00 + c10[0] * w10 + c01[0] * w01 + c11[0] * w11;
            gg[k] = c00[1] * w00 + c10[1] * w10 + c01[1] * w01 + c11[1] * w11;
            bb[k] = c00[2] * w00 + c10[2] * w10 + c01[2] * w01 + c11[2] * w11;
            aa[k] = c00[3] * w00 + c10[3] * w10 + c01[3] * w01 + c11[3] * w11;
          }
          return {f4{rr[0], rr[1], rr[2], rr[3]}, f4{gg[0], gg[1], gg[2], gg[3]},
                  f4{bb[0], bb[1], bb[2], bb[3]}, f4{aa[0], aa[1], aa[2], aa[3]}};
        }
      };
      """;

  private static final Pattern CPU_FORBIDDEN = Pattern.compile(
      "[#\"'\\\\]|__|\\b(?:asm|extern|goto|sizeof|alignof|typeof|namespace|template|operator|typedef|using|include|pragma|attribute)\\b");

  /**
   * Translates AGSL to a 4-wide ARM64 NEON C++17 source exporting {@code apksim_cpu_render}, or returns
   * null if the shader uses a uniform type or construct not supported by the SIMD backend.
   */
  static String translateCpu(String source) {
    try {
      String src = stripComments(source);
      if (CPU_FORBIDDEN.matcher(src).find()) return null;
      src = PRECISION.matcher(src).replaceAll("");
      List<String> statements = splitTopLevel(src);
      StringBuilder constants = new StringBuilder();
      StringBuilder structs = new StringBuilder();
      StringBuilder methods = new StringBuilder();
      StringBuilder uFields = new StringBuilder();
      StringBuilder sMembers = new StringBuilder();
      StringBuilder copies = new StringBuilder();
      StringBuilder childMembers = new StringBuilder();
      int childCount = 0;
      boolean hasUniforms = false;
      boolean hasMain = false;
      for (String raw : statements) {
        String st = raw.trim();
        if (st.isEmpty()) continue;
        if (st.startsWith("#")) return null;
        Matcher u = UNIFORM.matcher(st);
        if (u.matches()) {
          String mslType = mapTokens(u.group(1));
          if (mslType.equals("shader")) {
            for (String n : u.group(2).replace(";", "").split(",")) {
              String name = n.trim();
              if (name.contains("[") || childCount >= 8) return null;
              int slot = childCount++;
              String member = rename(name);
              childMembers.append("  AgslChild ").append(member).append(";\n");
              copies.append("    s.").append(member).append(".pixels = inputs[").append(slot).append("].pixels;\n");
              copies.append("    s.").append(member).append(".w = inputs[").append(slot).append("].w;\n");
              copies.append("    s.").append(member).append(".h = inputs[").append(slot).append("].h;\n");
              copies.append("    s.").append(member).append(".stride = inputs[").append(slot).append("].stride;\n");
              copies.append("    s.").append(member).append(".clampEdges = (childClamp >> ").append(slot).append(") & 1;\n");
            }
            continue;
          }
          if (mslType.equals("colorFilter") || mslType.equals("blender")) return null;
          String uType = cpuUniformType(mslType);
          String sType = cpuShaderType(mslType);
          if (uType == null || sType == null) return null;
          hasUniforms = true;
          String names = u.group(2).replace(";", "");
          for (String n : names.split(",")) {
            String name = n.trim();
            int count = 1;
            int bracket = name.indexOf('[');
            if (bracket >= 0) {
              count = Integer.parseInt(name.substring(bracket + 1, name.indexOf(']')).trim());
              name = name.substring(0, bracket).trim();
            }
            String member = rename(name);
            uFields.append("  ").append(uType).append(' ').append(member);
            sMembers.append("  ").append(sType).append(' ').append(member);
            if (count > 1) {
              uFields.append('[').append(count).append(']');
              sMembers.append('[').append(count).append(']');
              copies.append("    for (int i = 0; i < ").append(count).append("; i++) s.").append(member).append("[i] = ")
                  .append(cpuBroadcast(mslType, "u." + member + "[i]")).append(";\n");
            } else {
              copies.append("    s.").append(member).append(" = ").append(cpuBroadcast(mslType, "u." + member)).append(";\n");
            }
            uFields.append(";\n");
            sMembers.append(";\n");
          }
        } else if (st.startsWith("const ") && !st.contains("{")) {
          constants.append("static const ").append(mapTokensCpu(st.substring(6))).append('\n');
        } else if (st.startsWith("struct ")) {
          structs.append(mapTokensCpu(st)).append(st.endsWith(";") ? "\n" : ";\n");
        } else if (st.endsWith("}")) {
          String fn = translateParamsCpu(st);
          String mapped = mapTokensCpu(fn);
          if (mapped.contains("agsl_main")) hasMain = true;
          methods.append(mapped).append('\n');
        } else if (!st.contains("(") || st.contains("=")) {
          methods.append(mapTokensCpu(st)).append('\n');
        }
      }
      if (!hasMain) return null;
      return CPU_PRELUDE + constants + structs
          + "struct Uniforms {\n" + uFields + (hasUniforms ? "" : "  float unused;\n") + "};\n"
          + "struct Shader {\n" + sMembers + childMembers + methods + "};\n"
          + """
          struct ApksimRenderCtx {
            const Uniforms *u;
            float m0, m1, m2, m3, m4, m5;
            const ApksimCpuInput *inputs;
            uint32_t childClamp;
            uint32_t *out;
            int w, h;
          };
          static inline u4 apksim_pack_ch(f4 v) {
            v = vselect(v == v, v, (f4)0.0f);
            v = __builtin_elementwise_max((f4)0.0f, __builtin_elementwise_min((f4)1.0f, v));
            return __builtin_convertvector(v * 255.0f + 0.5f, u4);
          }
          static void apksim_render_tile(void *vp, size_t tile) {
            const ApksimRenderCtx &ctx = *reinterpret_cast<const ApksimRenderCtx *>(vp);
            const Uniforms &u = *ctx.u;
            const ApksimCpuInput *inputs = ctx.inputs;
            uint32_t childClamp = ctx.childClamp;
            Shader s;
          """ + copies + """
            int w = ctx.w, h = ctx.h;
            int y0 = (int)tile * 32;
            int y1 = y0 + 32 < h ? y0 + 32 : h;
            f4 voff = {0.5f, 1.5f, 2.5f, 3.5f};
            f4 vm0 = ctx.m0, vm1 = ctx.m1, vm2 = ctx.m2;
            f4 vm3 = ctx.m3, vm4 = ctx.m4, vm5 = ctx.m5;
            for (int y = y0; y < y1; y++) {
              uint32_t *row = ctx.out + (size_t)y * (size_t)w;
              f4 py = (float)y + 0.5f;
              f4 baseX = vm2 + vm1 * py;
              f4 baseY = vm5 + vm4 * py;
              for (int x = 0; x < w; x += 4) {
                f4 px = (float)x + voff;
                vfloat2 coord(baseX + vm0 * px, baseY + vm3 * px);
                vfloat4 c = s.agsl_main(coord);
                u4 R = apksim_pack_ch(c.r.v), G = apksim_pack_ch(c.g.v), B = apksim_pack_ch(c.b.v), A = apksim_pack_ch(c.a.v);
                u4 packed = (A << 24) | (R << 16) | (G << 8) | B;
                if (x + 4 <= w) {
                  row[x] = packed[0]; row[x + 1] = packed[1]; row[x + 2] = packed[2]; row[x + 3] = packed[3];
                } else {
                  for (int k = 0; x + k < w; k++) row[x + k] = packed[k];
                }
              }
            }
          }
          extern "C" void apksim_cpu_render(const void *uPtr, const float *m, const ApksimCpuInput *inputs,
              uint32_t childClamp, uint32_t *out, int w, int h) {
            ApksimRenderCtx ctx = {reinterpret_cast<const Uniforms *>(uPtr), m[0], m[1], m[2], m[3], m[4], m[5],
                inputs, childClamp, out, w, h};
            size_t tiles = (size_t)((h + 31) / 32);
            if (tiles <= 2 || (size_t)w * (size_t)h < 32768) {
              for (size_t t = 0; t < tiles; t++) apksim_render_tile(&ctx, t);
            } else {
              // 0x21 == QOS_CLASS_USER_INTERACTIVE on Darwin.
              dispatch_apply_f(tiles, dispatch_get_global_queue(0x21, 0), &ctx, apksim_render_tile);
            }
          }
          """;
    } catch (Throwable ignored) {
      return null;
    }
  }

  private static String cpuUniformType(String msl) {
    return switch (msl) {
      case "float" -> "float";
      case "int" -> "int";
      case "float2" -> "ufloat2";
      case "float3" -> "ufloat3";
      case "float4" -> "ufloat4";
      case "int2" -> "uint2_u";
      case "int3" -> "uint3_u";
      case "int4" -> "uint4_u";
      default -> null;
    };
  }

  private static String cpuShaderType(String msl) {
    return switch (msl) {
      case "float" -> "vfloat";
      case "int" -> "int";
      case "float2" -> "vfloat2";
      case "float3" -> "vfloat3";
      case "float4" -> "vfloat4";
      default -> null;
    };
  }

  private static String cpuBroadcast(String msl, String expr) {
    return switch (msl) {
      case "float" -> "vfloat(" + expr + ")";
      case "int" -> expr;
      case "float2" -> "vfloat2(" + expr + ".x, " + expr + ".y)";
      case "float3" -> "vfloat3(" + expr + ".x, " + expr + ".y, " + expr + ".z)";
      case "float4" -> "vfloat4(" + expr + ".x, " + expr + ".y, " + expr + ".z, " + expr + ".w)";
      default -> expr;
    };
  }

  private static String translateParamsCpu(String fn) {
    int open = fn.indexOf('(');
    int close = fn.indexOf(')');
    if (open < 0 || close < 0) return fn;
    String params = fn.substring(open, close + 1);
    params = PARAM_QUALIFIER.matcher(params).replaceAll("$3& $4");
    params = PARAM_IN.matcher(params).replaceAll("$1");
    return fn.substring(0, open) + params + fn.substring(close + 1);
  }

  private static String mapTokensCpu(String s) {
    Matcher m = TOKEN.matcher(s);
    StringBuilder b = new StringBuilder();
    int at = 0;
    while (m.find()) {
      if (m.start() > 0 && (Character.isDigit(s.charAt(m.start() - 1)) || s.charAt(m.start() - 1) == '.') && isNumberSuffix(s, m.start())) continue;
      b.append(s, at, m.start());
      String t = m.group();
      String mapped = CPU_TYPES.get(t);
      b.append(mapped != null ? mapped : rename(t));
      at = m.end();
    }
    return b.append(s.substring(at)).toString();
  }

  private static String translateParams(String fn) {
    int open = fn.indexOf('(');
    int close = fn.indexOf(')');
    if (open < 0 || close < 0) return fn;
    String params = fn.substring(open, close + 1);
    params = PARAM_QUALIFIER.matcher(params).replaceAll("thread $3& $4");
    params = PARAM_IN.matcher(params).replaceAll("$1");
    return fn.substring(0, open) + params + fn.substring(close + 1);
  }

  private static String rename(String id) {
    return RESERVED.contains(id) ? id + "_" : id;
  }

  private static String mapTokens(String s) {
    Matcher m = TOKEN.matcher(s);
    StringBuilder b = new StringBuilder();
    int at = 0;
    while (m.find()) {
      // Skip suffixes of numbers such as 1e5 or 2.0f, and swizzles/members are harmless.
      if (m.start() > 0 && (Character.isDigit(s.charAt(m.start() - 1)) || s.charAt(m.start() - 1) == '.') && isNumberSuffix(s, m.start())) continue;
      b.append(s, at, m.start());
      String t = m.group();
      String mapped = TYPES.get(t);
      b.append(mapped != null ? mapped : (s.startsWith("thread", m.start()) || t.equals("constant") ? t : rename(t)));
      at = m.end();
    }
    return b.append(s.substring(at)).toString();
  }

  private static boolean isNumberSuffix(String s, int at) {
    char prev = s.charAt(at - 1);
    if (Character.isDigit(prev)) return true;
    // ".xy" on an identifier is a member; "1.f" is a number.
    return at >= 2 && Character.isDigit(s.charAt(at - 2));
  }

  /** {alignment, size} of a type in a Metal struct. */
  private static int[] layoutOf(String t) throws Unsupported {
    return switch (t) {
      case "float", "int" -> new int[] {4, 4};
      case "bool" -> new int[] {1, 1};
      case "float2", "int2" -> new int[] {8, 8};
      case "float3", "float4", "int3", "int4" -> new int[] {16, 16};
      case "float2x2" -> new int[] {8, 16};
      case "float3x3" -> new int[] {16, 48};
      case "float4x4" -> new int[] {16, 64};
      default -> throw new Unsupported("uniform type " + t);
    };
  }

  private static int align(int v, int a) {
    return (v + a - 1) / a * a;
  }

  /** Strips // and /* *&#47; comments in a single left-to-right pass so one comment syntax cannot mask the other. */
  private static String stripComments(String s) {
    StringBuilder out = new StringBuilder(s.length());
    int n = s.length();
    int i = 0;
    while (i < n) {
      char c = s.charAt(i);
      if (c == '/' && i + 1 < n) {
        char next = s.charAt(i + 1);
        if (next == '/') {
          out.append(' ');
          i += 2;
          while (i < n && s.charAt(i) != '\n') i++;
          continue;
        }
        if (next == '*') {
          out.append(' ');
          i += 2;
          while (i + 1 < n && !(s.charAt(i) == '*' && s.charAt(i + 1) == '/')) i++;
          i = (i + 1 < n) ? i + 2 : n;
          continue;
        }
      }
      out.append(c);
      i++;
    }
    return out.toString();
  }

  /** Splits into top-level declarations: up to a ';' at depth 0, or the close of a function body. */
  private static List<String> splitTopLevel(String s) {
    List<String> out = new ArrayList<>();
    int depth = 0;
    int start = 0;
    boolean isStruct = false;
    for (int i = 0; i < s.length(); i++) {
      char c = s.charAt(i);
      if (c == '{') {
        if (depth == 0) isStruct = s.substring(start, i).trim().startsWith("struct");
        depth++;
      } else if (c == '}') {
        depth--;
        if (depth == 0 && !isStruct) {
          out.add(s.substring(start, i + 1));
          start = i + 1;
        }
      } else if (c == ';' && depth == 0) {
        out.add(s.substring(start, i + 1));
        start = i + 1;
        isStruct = false;
      }
    }
    if (start < s.length()) out.add(s.substring(start));
    return out;
  }
}
