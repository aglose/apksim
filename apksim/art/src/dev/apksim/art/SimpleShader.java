package dev.apksim.art;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * The GLSL ES 1.00 / 3.00 subset the software renderer executes. Parse the entire source:
 * another statement, operation or declaration must fail compilation, not silently disappear.
 */
final class SimpleShader {
  record Attr(String name, int components, int location) {}
  record Varying(String name, int components) {}

  record UvTransform(String matrix, float scale, float offset, float z, float w) {}

  record Vertex(Attr position, List<String> matrices, Attr uvAttr, String uvVarying, UvTransform uvTransform,
                Attr colorAttr, String colorVarying, int colorVaryingComponents,
                float z, float w, float colorAlpha, Map<String, Attr> inputs, List<String> uniforms) {
    String attribute() { return position.name(); }
    int components() { return position.components(); }
  }

  record Term(Kind kind, String name, String varying, int argb) {
    enum Kind { LITERAL, UNIFORM_COLOR, VARYING_COLOR, TEXTURE, ADD, SCALAR }
  }

  record Fragment(List<Term> terms, Map<String, String> uniforms, Map<String, Integer> inputs) {
    /** Single-uniform color shortcut when there is no texture or varying color. */
    String colorUniform() {
      for (Term t : terms) if (t.kind() == Term.Kind.UNIFORM_COLOR) return t.name();
      return null;
    }
    String uvVarying() {
      for (Term t : terms) if (t.kind() == Term.Kind.TEXTURE) return t.varying();
      return null;
    }
    String colorVarying() {
      for (Term t : terms) if (t.kind() == Term.Kind.VARYING_COLOR) return t.name();
      return null;
    }
    int literalArgb() {
      for (Term t : terms) if (t.kind() == Term.Kind.LITERAL) return t.argb();
      return 0xffffffff;
    }
    boolean constantOnly() {
      return terms.size() == 1 && (terms.get(0).kind() == Term.Kind.LITERAL || terms.get(0).kind() == Term.Kind.UNIFORM_COLOR);
    }
  }

  private static final Pattern TOKEN = Pattern.compile(
      "\\s+|//[^\\r\\n]*|/\\*(?s:.*?)\\*/|[A-Za-z_][A-Za-z_0-9]*|(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?|.");
  private final Matcher lexer;
  private String token;
  private int offset;
  private boolean es3, external;

  SimpleShader(String source) {
    lexer = TOKEN.matcher(ShaderDirectives.expand(source));
    next();
  }

  private void next() {
    while (lexer.find()) {
      token = lexer.group();
      offset = lexer.start();
      if (!token.isBlank() && !token.startsWith("//") && !token.startsWith("/*")) return;
    }
    token = "";
  }

  private IllegalArgumentException expected(String syntax) {
    return new IllegalArgumentException("Software GLSL at " + offset + " expected " + syntax +
        ", got " + (token.isEmpty() ? "end of shader" : token));
  }

  private boolean take(String text) {
    if (!text.equals(token)) return false;
    next();
    return true;
  }

  private void require(String text) { if (!take(text)) throw expected(text); }

  private String identifier() {
    String name = token;
    if (!name.matches("[A-Za-z_][A-Za-z_0-9]*") || name.startsWith("gl_") || name.contains("__") ||
        switch (name) {
          case "int", "float", "void", "uniform", "attribute", "varying", "in", "out", "layout", "const", "main",
               "vec2", "vec3", "vec4", "mat4", "sampler2D", "samplerExternalOES", "bool", "if", "else", "return", "discard",
               "precision", "lowp", "mediump", "highp" -> true;
          default -> false;
        }) throw expected("an identifier");
    next();
    return name;
  }

  private int nonNegativeInt() {
    String raw = token;
    if (!raw.matches("[0-9]+")) throw expected("a non-negative integer");
    next();
    return Integer.parseInt(raw);
  }

  private boolean qualifier() { return take("lowp") || take("mediump") || take("highp"); }

  private boolean header() {
    boolean first = true;
    while (take("#")) {
      if (first && take("version")) {
        if (take("300")) { require("es"); es3 = true; }
        else require("100");
      } else {
        require("extension");
        require(es3 ? "GL_OES_EGL_image_external_essl3" : "GL_OES_EGL_image_external");
        require(":");
        if (!take("require") && !take("enable")) throw expected("require or enable");
        external = true;
      }
      first = false;
    }
    boolean floatPrecision = false;
    while (take("precision")) {
      if (!qualifier()) throw expected("a precision qualifier");
      if (take("float")) floatPrecision = true;
      else if (!take("int") && !take("sampler2D") && !(external && take("samplerExternalOES"))) throw expected("float, int or a sampler");
      require(";");
    }
    return floatPrecision;
  }

  private int vecComponents() {
    if (take("vec2")) return 2;
    if (take("vec3")) return 3;
    if (take("vec4")) return 4;
    throw expected("vec2, vec3 or vec4");
  }

  private float number() {
    boolean minus = take("-");
    if (!minus) take("+");
    if (token.isEmpty() || (!token.contains(".") && !token.contains("e") && !token.contains("E")))
      throw expected("a floating point literal");
    float f;
    try { f = Float.parseFloat(token); }
    catch (NumberFormatException e) { throw expected("a floating point literal"); }
    if (!Float.isFinite(f)) throw expected("a finite number");
    next();
    return minus ? -f : f;
  }

  private int layoutLocation() {
    if (!es3 || !take("layout")) return -1;
    require("("); require("location"); require("=");
    int loc = nonNegativeInt();
    require(")");
    return loc;
  }

  Vertex vertex() {
    header();
    Map<String, Attr> inputs = new LinkedHashMap<>();
    Map<String, Integer> varyings = new LinkedHashMap<>();
    List<String> matUniforms = new ArrayList<>();
    while (!token.equals("void") && !token.isEmpty()) {
      int loc = layoutLocation();
      if (loc >= 0) {
        require("in");
        qualifier();
        int comp = vecComponents();
        String name = identifier();
        require(";");
        if (inputs.put(name, new Attr(name, comp, loc)) != null) throw expected("unique attribute");
      } else if ((!es3 && take("attribute")) || (es3 && take("in"))) {
        qualifier();
        int comp = vecComponents();
        String name = identifier();
        require(";");
        if (inputs.put(name, new Attr(name, comp, -1)) != null) throw expected("unique attribute");
      } else if (take("uniform")) {
        qualifier();
        require("mat4");
        String name = identifier();
        require(";");
        if (matUniforms.contains(name)) throw expected("unique uniform");
        matUniforms.add(name);
      } else if ((!es3 && take("varying")) || (es3 && take("out"))) {
        qualifier();
        int comp = vecComponents();
        String name = identifier();
        require(";");
        if (varyings.put(name, comp) != null) throw expected("unique varying");
      } else {
        throw expected("attribute, in, uniform, varying, out or void main");
      }
    }
    require("void"); require("main"); require("("); take("void"); require(")"); require("{");
    Attr position = null, uvAttr = null, colorAttr = null;
    String uvVarying = null, colorVarying = null;
    UvTransform uvTransform = null;
    int colorVaryingComp = 0;
    float z = 0, w = 1, colorAlpha = 1;
    List<String> appliedMatrices = new ArrayList<>();
    while (!take("}")) {
      if (take("gl_Position")) {
        if (position != null) throw expected("single gl_Position assignment");
        require("=");
        while (matUniforms.contains(token)) {
          appliedMatrices.add(token);
          next();
          require("*");
        }
        if (take("vec4")) {
          require("(");
          String attrName = token;
          Attr a = inputs.get(attrName);
          if (a == null) throw expected("a position attribute");
          next();
          position = a;
          if (a.components() == 2) { require(","); z = number(); }
          if (a.components() < 4) { require(","); w = number(); }
          require(")");
        } else {
          Attr a = inputs.get(token);
          if (a == null || a.components() != 4) throw expected("vec4 or a vec4 attribute");
          next();
          position = a;
        }
        require(";");
      } else if (varyings.containsKey(token)) {
        String outName = token;
        int outComp = varyings.get(outName);
        next();
        require("=");
        Attr src;
        float alpha = 1f;
        if (outComp == 2 && take("(")) {
          // Transform a vec2 input, optionally mapped from clip space to texture coordinates.
          String matrix = identifier();
          if (!matUniforms.contains(matrix)) throw expected("a mat4 uniform");
          require("*"); require("vec4"); require("(");
          src = inputs.get(identifier());
          if (src == null || src.components() != 2) throw expected("a vec2 attribute");
          float scale = take("*") ? number() : 1;
          float offset = take("+") ? number() : 0;
          require(","); float tz = number();
          require(","); float tw = number();
          require(")"); require(")"); require("."); require("xy");
          uvTransform = new UvTransform(matrix, scale, offset, tz, tw);
        } else if (outComp == 4 && take("vec4")) {
          require("(");
          src = inputs.get(token);
          if (src == null || src.components() != 3) throw expected("a vec3 attribute");
          next();
          require(",");
          alpha = number();
          require(")");
        } else {
          src = inputs.get(token);
          if (src == null || src.components() != outComp) throw expected("a matching input attribute");
          next();
          if (outComp == 2 && (token.equals("*") || token.equals("+"))) {
            float scale = take("*") ? number() : 1;
            float offset = take("+") ? number() : 0;
            uvTransform = new UvTransform(null, scale, offset, 0, 1);
          }
        }
        require(";");
        if (outComp == 2) {
          if (uvVarying != null) throw expected("a single vec2 varying");
          uvVarying = outName;
          uvAttr = src;
        } else {
          if (colorVarying != null) throw expected("a single color varying");
          colorVarying = outName;
          colorAttr = src;
          colorVaryingComp = outComp;
          colorAlpha = alpha;
        }
      } else {
        throw expected("gl_Position or varying assignment");
      }
    }
    if (!token.isEmpty()) throw expected("end of shader");
    if (position == null) throw expected("gl_Position assignment");
    return new Vertex(position, appliedMatrices, uvAttr, uvVarying, uvTransform, colorAttr, colorVarying,
        colorVaryingComp, z, w, colorAlpha, inputs, matUniforms);
  }

  Fragment fragment() {
    boolean floatPrecision = header();
    Map<String, String> uniforms = new LinkedHashMap<>();
    Map<String, Integer> inputs = new LinkedHashMap<>();
    String output = es3 ? null : "gl_FragColor";
    while (!token.equals("void") && !token.isEmpty()) {
      int loc = layoutLocation();
      if (loc >= 0) {
        if (loc != 0) throw expected("location = 0");
        require("out");
        qualifier();
        require("vec4");
        if (output != null) throw expected("single fragment output");
        output = identifier();
        require(";");
      } else if (take("uniform")) {
        boolean q = qualifier();
        String kind;
        if (take("vec4")) {
          if (!q && !floatPrecision) throw expected("float precision");
          kind = "vec4";
        } else if (take("sampler2D")) {
          kind = "sampler2D";
        } else if (external && take("samplerExternalOES")) {
          kind = "samplerExternalOES";
        } else {
          throw expected("vec4 or a sampler");
        }
        String name = identifier();
        if (uniforms.containsKey(name) || uniforms.containsKey(name + "[0]")) throw expected("unique uniform");
        if (kind.startsWith("sampler") && take("[")) {
          int size = nonNegativeInt();
          require("]");
          if (size < 1 || size > 16) throw expected("1 to 16 samplers");
          for (int i = 0; i < size; i++) uniforms.put(name + "[" + i + "]", kind);
        } else uniforms.put(name, kind);
        require(";");
      } else if ((!es3 && take("varying")) || (es3 && take("in"))) {
        boolean q = qualifier();
        if (!q && !floatPrecision) throw expected("float precision");
        int comp = vecComponents();
        String name = identifier();
        require(";");
        if (inputs.put(name, comp) != null) throw expected("unique varying");
      } else if (es3 && take("out")) {
        qualifier();
        require("vec4");
        if (output != null) throw expected("single fragment output");
        output = identifier();
        require(";");
      } else {
        throw expected("uniform, varying, in, out or void main");
      }
    }
    if (!es3 && !floatPrecision && uniforms.isEmpty() && inputs.isEmpty()) throw expected("float precision");
    if (output == null) throw expected("fragment output declaration");
    require("void"); require("main"); require("("); take("void"); require(")"); require("{");
    require(output); require("=");
    List<Term> terms = new ArrayList<>(2);
    do {
      if (!terms.isEmpty()) terms.add(new Term(Term.Kind.ADD, null, null, 0));
      boolean vector = false;
      do {
        if (terms.size() >= 64) throw expected("at most 64 fragment terms");
        if (!token.isEmpty() && ".-+0123456789".indexOf(token.charAt(0)) >= 0) {
          terms.add(new Term(Term.Kind.SCALAR, null, null, Float.floatToIntBits(number())));
        } else {
          terms.add(parseFragTerm(uniforms, inputs));
          vector = true;
        }
      } while (take("*"));
      if (!vector) throw expected("a vector color");
    } while (take("+"));
    require(";"); require("}");
    if (!token.isEmpty()) throw expected("end of shader");
    return new Fragment(terms, uniforms, inputs);
  }

  private Term parseFragTerm(Map<String, String> uniforms, Map<String, Integer> inputs) {
    if (take("vec4")) {
      require("(");
      float r = number(), g = r, b = r, a = r;
      if (take(",")) { g = number(); require(","); b = number(); require(","); a = number(); }
      require(")");
      return new Term(Term.Kind.LITERAL, null, null, color(r, g, b, a));
    }
    if ((!es3 && take("texture2D")) || (es3 && take("texture"))) {
      require("(");
      String sampler = identifier();
      if (take("[")) {
        sampler += "[" + nonNegativeInt() + "]";
        require("]");
      }
      if (!"sampler2D".equals(uniforms.get(sampler)) && !"samplerExternalOES".equals(uniforms.get(sampler))) throw expected("a sampler uniform");
      require(",");
      String uv = token;
      if (!Integer.valueOf(2).equals(inputs.get(uv))) throw expected("a vec2 varying");
      next();
      require(")");
      return new Term(Term.Kind.TEXTURE, sampler, uv, 0);
    }
    if ("vec4".equals(uniforms.get(token))) {
      String name = token;
      next();
      return new Term(Term.Kind.UNIFORM_COLOR, name, null, 0);
    }
    Integer comp = inputs.get(token);
    if (comp != null && (comp == 3 || comp == 4)) {
      String name = token;
      next();
      return new Term(Term.Kind.VARYING_COLOR, name, null, 0);
    }
    throw expected("vec4, color uniform, color varying or texture sample");
  }

  static int color(float r, float g, float b, float a) {
    return channel(a) << 24 | channel(r) << 16 | channel(g) << 8 | channel(b);
  }

  private static int channel(float f) { return Math.round(255 * Math.max(0, Math.min(1, f))); }
}
