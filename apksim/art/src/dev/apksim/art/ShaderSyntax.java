package dev.apksim.art;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.HashMap;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Parses AGSL source into a tree. Types stay names here, ShaderCode gives them meaning. */
final class ShaderSyntax {
  /**
   * One syntax node. Expressions: num, bool, id, call, eval, field, index, unary, post, bin, assign, cond, comma.
   * Statements: block, declare, var, if, for, while, do, return, break, continue, discard, do-nothing.
   */
  record Node(String kind, String text, List<Node> kids, int line) {
    Node kid(int i) { return kids.get(i); }
  }
  record Name(String type, String name, int array) {}
  record Function(String type, String name, List<Name> args, List<String> modes, Node body, Set<String> assigned) {}
  record Uniform(String type, String name, int array, boolean color) {}

  private static final Pattern TOKEN = Pattern.compile("(//[^\\n]*|/\\*.*?\\*/|\\s+)"
      + "|([a-zA-Z_$][a-zA-Z_0-9]*)|((?:[0-9]+\\.?[0-9]*|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?[fFuU]?)"
      + "|(\\+\\+|--|[-+*/%<>=!&|^]=|&&|\\|\\||\\^\\^|<<|>>|.)", Pattern.DOTALL);
  private static final Set<String> SKIP = Set.of("const", "highp", "mediump", "lowp", "in", "inline", "noinline", "$pure");

  final List<Uniform> uniforms = new ArrayList<>();
  final Map<String, List<Function>> functions = new HashMap<>();
  final Map<String, List<Name>> structs = new HashMap<>();
  final List<Node> globals = new ArrayList<>();
  private final List<String> tokens = new ArrayList<>();
  private final List<Integer> lines = new ArrayList<>();
  private Set<String> assigned = new HashSet<>();
  private int at, depth;

  ShaderSyntax(String source) {
    Matcher m = TOKEN.matcher(source);
    int line = 1, from = 0;
    while (from < source.length()) {
      m.region(from, source.length());
      if (!m.lookingAt()) throw error("character " + source.charAt(from));
      String s = m.group();
      if (m.group(1) == null) {
        tokens.add(s);
        lines.add(line);
      }
      line += s.chars().filter(c -> c == '\n').count();
      from = m.end();
    }
    while (at < tokens.size()) top();
  }

  private int line() { return lines.isEmpty() ? 1 : lines.get(Math.min(at, lines.size() - 1)); }

  /** The exception RuntimeShader's constructor throws for source that does not compile. */
  private Vm.Thrown error(String message) {
    return new Vm.Thrown(new IllegalArgumentException("error: " + line() + ": " + message));
  }

  private String peek(int ahead) { return at + ahead < tokens.size() ? tokens.get(at + ahead) : ""; }
  private String peek() { return peek(0); }
  private String next() {
    if (at >= tokens.size()) throw error("unexpected end of source");
    return tokens.get(at++);
  }
  private boolean take(String token) {
    if (!peek().equals(token)) return false;
    at++;
    return true;
  }
  private void expect(String token) { if (!take(token)) throw error("expected '" + token + "', but found '" + peek() + "'"); }
  private String identifier() {
    String s = next();
    if (!Character.isJavaIdentifierStart(s.charAt(0))) throw error("expected an identifier, but found '" + s + "'");
    return s;
  }
  private Node node(String kind, String text, Node... kids) { return new Node(kind, text, List.of(kids), line()); }

  private void skip() { while (SKIP.contains(peek())) at++; }

  private boolean type() {
    String s = peek();
    return ShaderCode.known(s) || structs.containsKey(s) || s.equals("void");
  }

  private int array(int before) {
    if (!take("[")) return before;
    if (before != 0) throw new UnsupportedOperationException("AGSL arrays of arrays");
    if (take("]")) return -1;
    int size = constant(expression());
    if (size <= 0) throw error("array size must be positive");
    expect("]");
    return size;
  }

  private int constant(Node n) {
    if (n.kind.equals("num")) return Integer.parseInt(n.text);
    if (n.kind.equals("bin")) {
      int a = constant(n.kid(0)), b = constant(n.kid(1));
      switch (n.text) {
        case "+": return a + b;
        case "-": return a - b;
        case "*": return a * b;
        case "/": return a / b;
        default: break;
      }
    }
    if (n.kind.equals("id")) for (Node g : globals) for (Node v : g.kids)
      if (v.text.equals(n.text) && !v.kids.isEmpty()) return constant(v.kid(0));
    throw error("array size must be an integer constant");
  }

  private void top() {
    if (take(";")) return;
    if (take("#")) {
      int line = lines.get(at - 1);
      if (!peek().equals("version") && !peek().equals("extension")) throw new UnsupportedOperationException("AGSL directive #" + peek());
      while (at < tokens.size() && lines.get(at) == line) at++;
      return;
    }
    boolean color = false;
    if (take("layout")) {
      expect("(");
      while (!take(")")) color |= next().equals("color");
    }
    if (take("uniform")) {
      skip();
      String type = identifier();
      int array = array(0);
      do {
        String name = identifier();
        uniforms.add(new Uniform(type, name, array(array), color));
      } while (take(","));
      expect(";");
      return;
    }
    if (peek().equals("struct")) {
      at++;
      String name = identifier();
      List<Name> fields = new ArrayList<>();
      expect("{");
      while (!take("}")) {
        skip();
        String type = identifier();
        int array = array(0);
        do {
          String field = identifier();
          fields.add(new Name(type, field, array(array)));
        } while (take(","));
        expect(";");
      }
      structs.put(name, fields);
      expect(";");
      return;
    }
    skip();
    if (!type()) throw error("expected a declaration, but found '" + peek() + "'");
    if (peek(2).equals("(")) {
      String type = next(), name = identifier();
      expect("(");
      List<Name> args = new ArrayList<>();
      List<String> modes = new ArrayList<>();
      if (!take(")") && !(peek().equals("void") && peek(1).equals(")") && (at += 2) > 0)) {
        do {
          String mode = "";
          while (SKIP.contains(peek()) || peek().equals("out") || peek().equals("inout")) {
            String s = next();
            if (s.endsWith("out")) mode = mode.isEmpty() ? s : mode;
          }
          String kind = identifier();
          int array = array(0);
          String arg = Character.isJavaIdentifierStart(peek().charAt(0)) ? next() : "";
          args.add(new Name(kind, arg, array(array)));
          modes.add(mode);
        } while (take(","));
        expect(")");
      }
      if (take(";")) return; // a prototype
      assigned = new HashSet<>();
      Node body = statement();
      functions.computeIfAbsent(name, k -> new ArrayList<>()).add(new Function(type, name, args, modes, body, assigned));
      return;
    }
    globals.add(declaration());
    expect(";");
  }

  private Node declaration() {
    String type = next();
    int array = array(0);
    List<Node> vars = new ArrayList<>();
    do {
      String name = identifier();
      int size = array(array);
      Node value = take("=") ? assignment() : null;
      vars.add(node("var:" + size, name, value == null ? new Node[0] : new Node[]{value}));
    } while (take(","));
    return new Node("declare", type, vars, line());
  }

  private Node statement() {
    if (++depth > 200) throw error("exceeded max statement nesting");
    try {
      if (take("{")) {
        List<Node> all = new ArrayList<>();
        while (!take("}")) all.add(statement());
        return new Node("block", "", all, line());
      }
      if (take(";")) return node("block", "");
      if (take("if")) {
        expect("(");
        Node test = expression();
        expect(")");
        Node then = statement();
        return take("else") ? node("if", "", test, then, statement()) : node("if", "", test, then);
      }
      if (take("for")) {
        expect("(");
        Node init = take(";") ? node("block", "") : simple();
        Node test = peek().equals(";") ? node("bool", "true") : expression();
        expect(";");
        Node step = peek().equals(")") ? node("block", "") : node("run", "", expression());
        expect(")");
        return node("for", "", init, test, step, statement());
      }
      if (take("while")) {
        expect("(");
        Node test = expression();
        expect(")");
        return node("for", "", node("block", ""), test, node("block", ""), statement());
      }
      if (take("do")) {
        Node body = statement();
        expect("while");
        expect("(");
        Node test = expression();
        expect(")");
        expect(";");
        return node("do", "", test, body);
      }
      if (take("return")) {
        Node out = peek().equals(";") ? node("return", "") : node("return", "", expression());
        expect(";");
        return out;
      }
      for (String jump : new String[]{"break", "continue", "discard"}) if (take(jump)) {
        expect(";");
        return node(jump, "");
      }
      return simple();
    } finally { depth--; }
  }

  private Node simple() {
    skip();
    boolean declares = type() && Character.isJavaIdentifierStart((peek(1) + " ").charAt(0));
    if (type() && peek(1).equals("[")) {
      int i = 2;
      while (!peek(i).equals("]") && !peek(i).isEmpty()) i++;
      declares = Character.isJavaIdentifierStart((peek(i + 1) + " ").charAt(0));
    }
    Node out = declares ? declaration() : node("run", "", expression());
    expect(";");
    return out;
  }

  private Node expression() {
    Node a = assignment();
    while (take(",")) a = node("comma", "", a, assignment());
    return a;
  }

  private void assigns(Node target) {
    Node n = target;
    while (!n.kids.isEmpty() && !n.kind.equals("id")) n = n.kid(0);
    if (!n.kind.equals("id")) throw error("cannot assign to this expression");
    assigned.add(n.text);
  }

  private Node assignment() {
    if (++depth > 200) throw error("exceeded max expression nesting");
    try {
      Node a = binary(0);
      if (take("?")) {
        Node yes = assignment();
        expect(":");
        return node("cond", "", a, yes, assignment());
      }
      String op = peek();
      if (op.equals("=") || op.length() == 2 && op.charAt(1) == '=' && "+-*/%&|^".indexOf(op.charAt(0)) >= 0) {
        at++;
        assigns(a);
        return node("assign", op.substring(0, op.length() - 1), a, assignment());
      }
      return a;
    } finally { depth--; }
  }

  private static int rank(String op) {
    return switch (op) {
      case "||" -> 1;
      case "^^" -> 2;
      case "&&" -> 3;
      case "|" -> 4;
      case "^" -> 5;
      case "&" -> 6;
      case "==", "!=" -> 7;
      case "<", ">", "<=", ">=" -> 8;
      case "<<", ">>" -> 9;
      case "+", "-" -> 10;
      case "*", "/", "%" -> 11;
      default -> 0;
    };
  }

  private Node binary(int above) {
    Node a = unary();
    while (rank(peek()) > above) {
      String op = next();
      a = node("bin", op, a, binary(rank(op)));
    }
    return a;
  }

  private Node unary() {
    String op = peek();
    if (op.equals("-") || op.equals("+") || op.equals("!") || op.equals("~") || op.equals("++") || op.equals("--")) {
      at++;
      if (++depth > 200) throw error("exceeded max expression nesting");
      Node a = unary();
      depth--;
      if (op.length() == 2) assigns(a);
      return node("unary", op, a);
    }
    Node a = primary();
    while (true) {
      if (take(".")) {
        String name = identifier();
        if (take("(")) a = call(name.equals("eval") ? "eval" : name, a);
        else a = node("field", name, a);
      } else if (take("[")) {
        a = node("index", "", a, expression());
        expect("]");
      } else if (peek().equals("++") || peek().equals("--")) {
        assigns(a);
        a = node("post", next(), a);
      } else return a;
    }
  }

  private Node call(String name, Node on) {
    List<Node> args = new ArrayList<>();
    if (on != null) args.add(on);
    if (!take(")")) {
      do {
        Node arg = assignment();
        args.add(arg);
        // Any variable passed whole may be an out parameter of a function declared earlier.
        Node root = arg;
        while (root.kind.equals("field") || root.kind.equals("index")) root = root.kid(0);
        if (on == null && root.kind.equals("id") && writes(name, args.size() - 1)) assigned.add(root.text);
      } while (take(","));
      expect(")");
    }
    return new Node(on == null ? "call" : "eval", name, args, line());
  }

  private boolean writes(String function, int arg) {
    for (Function f : functions.getOrDefault(function, List.of()))
      if (arg < f.modes.size() && !f.modes.get(arg).isEmpty()) return true;
    return false;
  }

  private Node primary() {
    if (take("(")) {
      Node a = expression();
      expect(")");
      return a;
    }
    String s = next();
    char c = s.charAt(0);
    if (Character.isDigit(c) || c == '.' && s.length() > 1) {
      if ("uU".indexOf(s.charAt(s.length() - 1)) >= 0) s = s.substring(0, s.length() - 1);
      return node("num", s);
    }
    if (s.equals("true") || s.equals("false")) return node("bool", s);
    if (!Character.isJavaIdentifierStart(c)) throw error("expected an expression, but found '" + s + "'");
    if (peek().equals("[") && (ShaderCode.known(s) || structs.containsKey(s))) {
      int size = array(0);
      expect("(");
      Node args = call(s, null);
      return new Node("array", s + ":" + (size < 0 ? args.kids.size() : size), args.kids, line());
    }
    return take("(") ? call(s, null) : node("id", s);
  }
}
