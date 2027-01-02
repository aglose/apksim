package dev.apksim.art;

import static dev.apksim.art.ShaderMath.*;

import dev.apksim.art.ShaderMath.Kernel;
import dev.apksim.art.ShaderProgram.Op;
import dev.apksim.art.ShaderSyntax.Function;
import dev.apksim.art.ShaderSyntax.Name;
import dev.apksim.art.ShaderSyntax.Node;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.BitSet;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Turns an AGSL tree into operations over registers, for ShaderProgram to compile. A register holds one channel of a
 * pixel. Guest functions are inlined. Branches and loops run under a mask register. Work that depends only on
 * uniforms runs once per paint.
 */
final class ShaderCode {

  /** One type: base f, i, b (float, int, bool), a matrix when cols > 1, an array when count > 0, or a struct. */
  record Type(char base, int cols, int rows, int count, String struct) {
    int size() { return cols * rows; }
    boolean scalar() { return cols == 1 && rows == 1 && count == 0 && struct == null; }
    boolean matrix() { return cols > 1; }
    Type element() { return new Type(base, cols, rows, 0, struct); }
  }
  private static final Type FLOAT = new Type('f', 1, 1, 0, null), INT = new Type('i', 1, 1, 0, null),
      BOOL = new Type('b', 1, 1, 0, null), VOID = new Type('v', 0, 0, 0, null);

  record Value(Type type, int[] regs) {}

  final Map<String, Value> uniforms = new HashMap<>();
  final List<String> children = new ArrayList<>();
  final Set<String> colors = new HashSet<>(); // uniforms with layout(color)
  final ShaderProgram once, each;
  final float[] state; // literals, by register
  final int[] in; // registers of main's parameters
  final int[] out;
  int registers;
  /** What {@link #each} was made of, for the GPU: its operations, and the literals by register, null elsewhere. */
  final List<Op> pixel;
  final Float[] constants;

  private final ShaderSyntax syntax;
  private final Map<Float, Integer> literals = new HashMap<>();
  private final List<Float> constant = new ArrayList<>();  // by register, null when not a literal
  private final List<Boolean> steady = new ArrayList<>();  // the same for every pixel of a paint
  private final List<Boolean> storage = new ArrayList<>(); // a variable that is written again
  private final List<Op> early = new ArrayList<>(), late = new ArrayList<>();
  private List<Op> code = late;
  private Scope scope;
  private Call call;
  private int mask = -1; // -1: every pixel
  private int size;

  private static final class Scope {
    final Scope outer;
    final Map<String, Value> vars = new HashMap<>();
    Scope(Scope outer) { this.outer = outer; }
  }

  /** One inlined function. */
  private static final class Call {
    final Call from;
    final Function function;
    final Type type;
    Value result;
    int gone = -1; // pixels that returned already
    Loop loop;
    Call(Call from, Function function, Type type) { this.from = from; this.function = function; this.type = type; }
  }
  private static final class Loop {
    final Loop outer;
    int broke = -1, skipped = -1;
    Loop(Loop outer) { this.outer = outer; }
  }

  // ---- types ----

  static Type type(String name) {
    switch (name) {
      case "void": return VOID;
      case "float", "half": return FLOAT;
      case "int", "short", "uint", "ushort": return INT;
      case "bool": return BOOL;
      default: break;
    }
    String s = name;
    char base;
    if (s.startsWith("float") || s.startsWith("half")) { base = 'f'; s = s.substring(s.startsWith("f") ? 5 : 4); }
    else if (s.startsWith("int")) { base = 'i'; s = s.substring(3); }
    else if (s.startsWith("short")) { base = 'i'; s = s.substring(5); }
    else if (s.startsWith("bool")) { base = 'b'; s = s.substring(4); }
    else if (s.startsWith("vec")) { base = 'f'; s = s.substring(3); }
    else if (s.startsWith("ivec")) { base = 'i'; s = s.substring(4); }
    else if (s.startsWith("bvec")) { base = 'b'; s = s.substring(4); }
    else if (s.startsWith("mat")) {
      s = s.substring(3);
      if (s.length() == 1) s = s + "x" + s;
      base = 'f';
    } else return null;
    if (s.length() == 1 && s.charAt(0) >= '2' && s.charAt(0) <= '4') return new Type(base, 1, s.charAt(0) - '0', 0, null);
    if (s.length() == 3 && s.charAt(1) == 'x' && s.charAt(0) >= '2' && s.charAt(0) <= '4' && s.charAt(2) >= '2' && s.charAt(2) <= '4')
      return new Type(base, s.charAt(0) - '0', s.charAt(2) - '0', 0, null);
    return null;
  }
  static boolean known(String name) { return type(name) != null; }

  private Type type(String name, int array) {
    Type t = type(name);
    if (t == null) {
      if (!syntax.structs.containsKey(name)) throw error("unknown type '" + name + "'");
      t = new Type('s', 0, 0, 0, name);
    }
    return array == 0 ? t : new Type(t.base, t.cols, t.rows, array, t.struct);
  }

  private int width(Type t) {
    int one = t.size();
    if (t.struct != null) {
      one = 0;
      for (Name f : syntax.structs.get(t.struct)) one += width(type(f.type(), f.array()));
    }
    return one * Math.max(1, t.count);
  }

  private static UnsupportedOperationException unsupported(String what) { return new UnsupportedOperationException("AGSL " + what); }
  private Vm.Thrown error(String message) { return new Vm.Thrown(new IllegalArgumentException("error: " + line + ": " + message)); }
  private int line = 1;

  // ---- registers ----

  private int register(boolean fixed, boolean variable) {
    if (registers > 200_000) throw unsupported("program size");
    constant.add(null);
    steady.add(fixed);
    storage.add(variable);
    return registers++;
  }

  private int literal(float v) {
    return literals.computeIfAbsent(v == 0 ? 0f : v, k -> {
      int r = register(true, false);
      constant.set(r, k);
      return r;
    });
  }

  private void emit(Op op) {
    if (++size > 65_536) throw unsupported("program size");
    code.add(op);
  }

  private int one(Kernel kernel, int a) {
    Float known = constant.get(a);
    if (known != null) return literal(kernel.one().of(known));
    int out = register(steady.get(a), false);
    compute(new ShaderProgram.Compute(kernel, out, a), out);
    return out;
  }

  private int two(Kernel kernel, int a, int b) {
    Float x = constant.get(a), y = constant.get(b);
    if (x != null && y != null) return literal(kernel.two().of(x, y));
    int out = register(steady.get(a) && steady.get(b), false);
    compute(new ShaderProgram.Compute(kernel, out, a, b), out);
    return out;
  }

  private void compute(Op op, int out) {
    if (steady.get(out)) early.add(op);
    else emit(op);
  }

  private int select(int test, int yes, int no) {
    Float known = constant.get(test);
    if (known != null) return known != 0 ? yes : no;
    if (yes == no) return yes;
    int out = register(steady.get(test) && steady.get(yes) && steady.get(no), false);
    compute(new ShaderProgram.Select(out, test, yes, no), out);
    return out;
  }

  /** Store under the current mask. */
  private void move(int to, int from) { move(to, from, mask); }
  private void move(int to, int from, int under) { if (to != from) emit(new ShaderProgram.Move(to, from, under)); }

  private int[] variable(int width) {
    int[] regs = new int[width];
    for (int i = 0; i < width; i++) regs[i] = register(false, true);
    return regs;
  }

  /** Assign several channels. Sources that alias destinations are read before any of them changes. */
  private void store(int[] to, int[] from) {
    boolean overlap = false;
    for (int i = 0; i < to.length; i++) for (int k = 0; k < i; k++) if (from[i] == to[k]) overlap = true;
    int[] source = from.clone();
    if (overlap) for (int i = 0; i < source.length; i++) if (storage.get(source[i])) {
      int copy = register(false, false);
      move(copy, source[i], -1);
      source[i] = copy;
    }
    for (int i = 0; i < to.length; i++) move(to[i], source[i]);
  }

  // ---- program ----

  ShaderCode(ShaderSyntax syntax) {
    this.syntax = syntax;
    scope = new Scope(null);
    for (ShaderSyntax.Uniform u : syntax.uniforms) {
      if (u.color()) colors.add(u.name());
      if (u.type().equals("shader") || u.type().equals("colorFilter") || u.type().equals("blender")) {
        children.add(u.name());
        continue;
      }
      Type t = type(u.type(), u.array());
      int[] regs = new int[width(t)];
      for (int i = 0; i < regs.length; i++) regs[i] = register(true, false);
      Value v = new Value(t, regs);
      uniforms.put(u.name(), v);
      scope.vars.put(u.name(), v);
    }
    for (Node g : syntax.globals) statement(g);
    List<Function> mains = syntax.functions.get("main");
    if (mains == null) throw new Vm.Thrown(new IllegalArgumentException("error: missing 'main' function"));
    Function main = mains.get(0);
    List<Value> args = new ArrayList<>();
    List<Integer> inputs = new ArrayList<>();
    for (Name a : main.args()) {
      Type t = type(a.type(), a.array());
      int[] regs = new int[width(t)];
      for (int i = 0; i < regs.length; i++) {
        regs[i] = register(true, false);
        steady.set(regs[i], false);
        inputs.add(regs[i]);
      }
      args.add(new Value(t, regs));
    }
    in = inputs.stream().mapToInt(i -> i).toArray();
    Value result = inline(main, args);
    if (result.regs.length != 4) throw error("'main' must return 'half4' or 'float4'");
    out = result.regs;
    state = new float[registers];
    BitSet fixed = new BitSet();
    for (int i = 0; i < registers; i++) if (constant.get(i) != null) state[i] = constant.get(i);
      else if (steady.get(i)) fixed.set(i);
    once = early.isEmpty() ? null : ShaderProgram.compile(early, constant, new BitSet(), fixed.stream().toArray());
    for (int i : in) fixed.set(i);
    each = ShaderProgram.compile(late, constant, fixed, out);
    boolean gpu = Gpu.chosen() != Gpu.Renderer.SOFTWARE;
    pixel = gpu ? ShaderProgram.useful(new ArrayList<>(late), out) : null;
    constants = gpu ? constant.toArray(new Float[0]) : null;
    early.clear();
    late.clear();
    scope = null;
    for (List<?> spent : List.of(constant, steady, storage)) spent.clear();
    literals.clear();
  }

  private Value inline(Function f, List<Value> args) {
    for (Call c = call; c != null; c = c.from) if (c.function == f)
      throw error("potential recursion (function call cycle) not allowed: " + f.name());
    Scope outer = scope;
    while (scope.outer != null) scope = scope.outer;
    scope = new Scope(scope);
    Call before = call;
    call = new Call(before, f, type(f.type(), 0));
    int here = mask;
    for (int i = 0; i < args.size(); i++) {
      Value v = args.get(i);
      if (f.assigned().contains(f.args().get(i).name())) {
        int[] own = variable(v.regs.length);
        store(own, v.regs);
        v = new Value(v.type, own);
      }
      scope.vars.put(f.args().get(i).name(), v);
    }
    boolean simple = straight(f.body());
    if (!simple && call.type != VOID) {
      call.result = new Value(call.type, variable(width(call.type)));
      for (int r : call.result.regs) move(r, literal(0), -1);
    }
    if (!simple) {
      call.gone = register(false, true);
      move(call.gone, literal(0), -1);
    }
    statements(f.body());
    Value result = call.result;
    // Out parameters go back to the caller's variables afterwards.
    List<Value> back = new ArrayList<>();
    for (int i = 0; i < args.size(); i++) back.add(scope.vars.get(f.args().get(i).name()));
    outs = back;
    mask = here;
    call = before;
    scope = outer;
    if (result == null) {
      if (!f.type().equals("void")) throw error("function '" + f.name() + "' can exit without returning a value");
      result = new Value(VOID, new int[0]);
    }
    return result;
  }
  private List<Value> outs;

  /** A body whose only return is its last statement. */
  private static boolean straight(Node body) {
    for (int i = 0; i < body.kids().size(); i++) {
      Node s = body.kid(i);
      if (s.kind().equals("return")) return i == body.kids().size() - 1;
      if (jumps(s, "return")) return false;
    }
    return true;
  }

  private static boolean jumps(Node n, String kind) {
    if (n.kind().equals(kind)) return true;
    if (!kind.equals("return") && (n.kind().equals("for") || n.kind().equals("do"))) return false;
    for (Node k : n.kids()) if (jumps(k, kind)) return true;
    return false;
  }

  private static boolean leaves(Node n) { return jumps(n, "return") || jumps(n, "break") || jumps(n, "continue"); }

  private int not(int r) { return one(NOT, r); }

  /** The part of a mask that has not returned, left the loop or skipped to its next round. */
  private int remaining(int m) {
    int r = m < 0 ? literal(1) : m;
    if (call.gone >= 0) r = two(AND, r, not(call.gone));
    if (call.loop != null) {
      if (call.loop.broke >= 0) r = two(AND, r, not(call.loop.broke));
      if (call.loop.skipped >= 0) r = two(AND, r, not(call.loop.skipped));
    }
    return r;
  }

  private void statement(Node n) {
    line = n.line();
    run(n);
  }

  private void statements(Node block) {
    // What follows a return, break or continue is a branch for the pixels that are still here.
    List<Op> outer = code;
    for (int i = 0; i < block.kids().size(); i++) {
      Node s = block.kid(i);
      statement(s);
      if (!leaves(s) || i + 1 == block.kids().size()) continue;
      mask = remaining(mask);
      List<Op> rest = new ArrayList<>();
      emit(new ShaderProgram.Branch(mask, rest));
      code = rest;
    }
    code = outer;
  }

  private void run(Node n) {
    switch (n.kind()) {
      case "block" -> {
        Scope outer = scope;
        scope = new Scope(outer);
        int before = mask;
        statements(n);
        mask = before;
        scope = outer;
      }
      case "run" -> value(n.kid(0), true);
      case "declare" -> {
        for (Node v : n.kids()) {
          int count = Integer.parseInt(v.kind().substring(4));
          Value value = v.kids().isEmpty() ? null : value(v.kid(0));
          Type t = type(n.text(), count < 0 ? value.type.count : count);
          if (value != null) value = convert(value, t);
          boolean written = call != null && call.function.assigned().contains(v.text());
          if (value == null || written || !settled(value)) {
            int[] own = variable(width(t));
            if (value == null) { int[] zero = new int[own.length]; Arrays.fill(zero, literal(0)); store(own, zero); }
            else store(own, value.regs);
            value = new Value(t, own);
          }
          scope.vars.put(v.text(), value);
        }
      }
      case "if" -> {
        int test = scalar(value(n.kid(0)), 'b');
        Float known = constant.get(test);
        if (known != null) {
          if (known != 0) statement(n.kid(1));
          else if (n.kids().size() > 2) statement(n.kid(2));
          return;
        }
        int before = mask;
        int yes = before < 0 ? test : two(AND, before, test);
        // The test may read variables that the branch writes, so both masks exist before either branch runs.
        if (storage.get(yes)) { int copy = register(false, false); move(copy, yes, -1); yes = copy; }
        int no = n.kids().size() > 2 ? before < 0 ? not(test) : two(AND, before, not(test)) : -1;
        branch(yes, n.kid(1));
        if (no >= 0) branch(no, n.kid(2));
        mask = before;
      }
      case "for", "do" -> loop(n);
      case "return" -> {
        Value v = n.kids().isEmpty() ? null : convert(value(n.kid(0)), call.type);
        if (call.gone < 0) { call.result = v; return; }
        if (v != null) store(call.result.regs, v.regs);
        move(call.gone, literal(1));
      }
      case "break" -> move(call.loop.broke, literal(1));
      case "continue" -> move(call.loop.skipped, literal(1));
      default -> throw unsupported(n.kind());
    }
  }

  private void branch(int under, Node body) {
    List<Op> outer = code, inner = new ArrayList<>();
    code = inner;
    mask = under;
    statement(body);
    code = outer;
    emit(new ShaderProgram.Branch(under, inner));
  }

  private void loop(Node n) {
    boolean post = n.kind().equals("do");
    Scope outer = scope;
    scope = new Scope(outer);
    int before = mask;
    Node body = n.kid(post ? 1 : 3);
    if (!post) statement(n.kid(0));
    Loop loop = new Loop(call.loop);
    int live = register(false, true);
    int start = mask;
    move(live, start < 0 ? literal(1) : start, -1);
    if (jumps(body, "break")) { loop.broke = register(false, true); move(loop.broke, literal(0), -1); }
    if (jumps(body, "continue")) loop.skipped = register(false, true);
    List<Op> outside = code, test = new ArrayList<>(), round = new ArrayList<>();
    code = test;
    mask = live;
    move(live, two(AND, live, scalar(value(n.kid(post ? 0 : 1)), 'b')), -1);
    code = round;
    call.loop = loop;
    mask = live;
    if (loop.skipped >= 0) move(loop.skipped, literal(0), -1);
    statement(body);
    int skipped = loop.skipped;
    loop.skipped = -1; // continue still runs the step
    if (leaves(body)) move(live, remaining(live), -1);
    loop.skipped = skipped;
    mask = live;
    if (!post) statement(n.kid(2));
    call.loop = loop.outer;
    code = outside;
    mask = before;
    scope = outer;
    emit(new ShaderProgram.Loop(live, test, round, post));
  }

  private boolean settled(Value v) {
    for (int r : v.regs) if (storage.get(r)) return false;
    return true;
  }

  // ---- expressions ----

  private Value value(Node n) { return value(n, false); }

  private int scalar(Value v, char base) {
    if (!v.type.scalar()) throw error("expected a scalar");
    return base == 'b' && v.type.base != 'b' ? one(TRUE, v.regs[0]) : base == 'i' && v.type.base == 'f' ? one(TRUNC, v.regs[0]) : v.regs[0];
  }

  /** Implicit conversions: literals and ints to float, and between precisions. */
  private Value convert(Value v, Type to) {
    if (v.type.equals(to)) return v;
    if (v.type.struct == null && to.struct == null && v.type.cols == to.cols && v.type.rows == to.rows && v.type.count == to.count
        && v.type.base == 'i' && to.base == 'f') return new Value(to, v.regs);
    throw error("type mismatch: expected '" + name(to) + "', but found '" + name(v.type) + "'");
  }

  private static String name(Type t) {
    if (t.struct != null) return t.struct + (t.count > 0 ? "[" + t.count + "]" : "");
    String base = switch (t.base) { case 'f' -> "float"; case 'i' -> "int"; case 'b' -> "bool"; default -> "void"; };
    return base + (t.matrix() ? t.cols + "x" + t.rows : t.rows > 1 ? "" + t.rows : "") + (t.count > 0 ? "[" + t.count + "]" : "");
  }

  private Value value(Node n, boolean unused) {
    line = n.line();
    switch (n.kind()) {
      case "num" -> {
        boolean whole = n.text().chars().allMatch(Character::isDigit);
        return new Value(whole ? INT : FLOAT, new int[]{literal(Float.parseFloat(n.text()))});
      }
      case "bool" -> { return new Value(BOOL, new int[]{literal(n.text().equals("true") ? 1 : 0)}); }
      case "id" -> { return find(n.text()); }
      case "comma" -> {
        value(n.kid(0));
        return value(n.kid(1));
      }
      case "field" -> { return field(value(n.kid(0)), n.text()); }
      case "index" -> { return index(value(n.kid(0)), value(n.kid(1))); }
      case "unary" -> {
        if (n.text().length() == 2) {
          Value v = value(n.kid(0));
          Value next = binary(n.text().substring(1), v, new Value(INT, new int[]{literal(1)}));
          assign(n.kid(0), next);
          return value(n.kid(0));
        }
        Value v = value(n.kid(0));
        return switch (n.text()) {
          case "+" -> v;
          case "-" -> each(v.type, v, r -> two(SUB, literal(0), r));
          case "!" -> each(BOOL, v, this::not);
          default -> throw unsupported("operator " + n.text());
        };
      }
      case "post" -> {
        Value v = value(n.kid(0));
        Value old = v;
        if (!unused) {
          int[] copy = new int[v.regs.length];
          for (int i = 0; i < copy.length; i++) { copy[i] = register(false, false); move(copy[i], v.regs[i], -1); }
          old = new Value(v.type, copy);
        }
        assign(n.kid(0), binary(n.text().substring(1), v, new Value(INT, new int[]{literal(1)})));
        return old;
      }
      case "bin" -> {
        Value a = value(n.kid(0));
        if (n.text().equals("&&") || n.text().equals("||")) {
          Float known = constant.get(scalar(a, 'b'));
          if (known != null && (known != 0) == n.text().equals("||")) return a;
        }
        return binary(n.text(), a, value(n.kid(1)));
      }
      case "assign" -> {
        Value v = value(n.kid(1));
        if (!n.text().isEmpty()) v = binary(n.text(), value(n.kid(0)), v);
        assign(n.kid(0), v);
        return v;
      }
      case "cond" -> {
        int test = scalar(value(n.kid(0)), 'b');
        Value a = value(n.kid(1)), b = value(n.kid(2));
        if (a.type.base == 'i' && b.type.base == 'f') a = convert(a, b.type);
        else b = convert(b, a.type);
        int[] regs = new int[a.regs.length];
        for (int i = 0; i < regs.length; i++) regs[i] = select(test, a.regs[i], b.regs[i]);
        return new Value(a.type, regs);
      }
      case "array" -> {
        int colon = n.text().indexOf(':');
        Type t = type(n.text().substring(0, colon), Integer.parseInt(n.text().substring(colon + 1)));
        return gather(t, t.element(), n);
      }
      case "eval" -> { return sample(n); }
      case "call" -> { return call(n); }
      default -> throw unsupported(n.kind());
    }
  }

  private Value gather(Type t, Type item, Node n) {
    if (n.kids().size() != t.count) throw error("invalid arguments to '" + name(t) + "' constructor");
    int[] regs = new int[width(t)];
    int at = 0;
    for (Node k : n.kids()) for (int r : convert(value(k), item).regs) regs[at++] = r;
    return new Value(t, regs);
  }

  private Value find(String name) {
    for (Scope s = scope; s != null; s = s.outer) {
      Value v = s.vars.get(name);
      if (v != null) return v;
    }
    throw error("unknown identifier '" + name + "'");
  }

  private interface Map1 { int of(int r); }
  private static Value each(Type t, Value v, Map1 map) {
    int[] regs = new int[v.regs.length];
    for (int i = 0; i < regs.length; i++) regs[i] = map.of(v.regs[i]);
    return new Value(t, regs);
  }

  private int[] range(Type of, String field) {
    int from = 0;
    for (Name f : syntax.structs.get(of.struct)) {
      int w = width(type(f.type(), f.array()));
      if (f.name().equals(field)) return new int[]{from, from + w};
      from += w;
    }
    throw error("type '" + of.struct + "' does not have a field named '" + field + "'");
  }

  private Type fieldType(Type of, String field) {
    for (Name f : syntax.structs.get(of.struct)) if (f.name().equals(field)) return type(f.type(), f.array());
    return null;
  }

  private Value field(Value v, String name) {
    if (v.type.struct != null && v.type.count == 0) {
      int[] r = range(v.type, name);
      return new Value(fieldType(v.type, name), Arrays.copyOfRange(v.regs, r[0], r[1]));
    }
    int[] regs = new int[name.length()];
    for (int i = 0; i < regs.length; i++) {
      char c = name.charAt(i);
      // 0 and 1 in a swizzle stand for those constants.
      regs[i] = c == '0' ? literal(0) : c == '1' ? literal(1) : v.regs[component(v.type, c)];
    }
    if (regs.length > 4) throw error("too many components in swizzle mask '" + name + "'");
    return new Value(new Type(v.type.base, 1, regs.length, 0, null), regs);
  }

  private int component(Type t, char c) {
    int i = "xyzwrgbastpqLTRB".indexOf(c) % 4;
    if (i < 0 || t.matrix() || t.count > 0 || t.struct != null || i >= t.rows)
      throw error("invalid swizzle component '" + c + "'");
    return i;
  }

  private Type item(Type t) {
    if (t.count > 0) return t.element();
    if (t.matrix()) return new Type(t.base, 1, t.rows, 0, null);
    if (t.struct == null && t.rows > 1) return new Type(t.base, 1, 1, 0, null);
    throw error("expected array, but found '" + name(t) + "'");
  }

  private Value index(Value v, Value i) {
    Type item = item(v.type);
    int w = width(item), count = v.regs.length / w, at = scalar(i, 'i');
    Float known = constant.get(at);
    if (known != null) {
      if (known < 0 || known >= count) throw error("index " + known.intValue() + " out of range for '" + name(v.type) + "'");
      return new Value(item, Arrays.copyOfRange(v.regs, known.intValue() * w, (known.intValue() + 1) * w));
    }
    int[] regs = Arrays.copyOf(v.regs, w);
    for (int k = 1; k < count; k++) {
      int here = two(EQ, at, literal(k));
      for (int c = 0; c < w; c++) regs[c] = select(here, v.regs[k * w + c], regs[c]);
    }
    return new Value(item, regs);
  }

  private void assign(Node target, Value v) {
    switch (target.kind()) {
      case "id" -> {
        Value to = find(target.text());
        store(to.regs, convert(v, to.type).regs);
      }
      case "field" -> {
        Value to = value(target.kid(0));
        if (to.type.struct == null && target.text().chars().distinct().count() != target.text().length())
          throw error("cannot write to the same swizzle field more than once");
        Value part = field(to, target.text());
        if (target.kid(0).kind().equals("index") && !fixed(target.kid(0).kid(1))) {
          // An element picked by a varying index: build the changed element, then write it whole.
          int[] regs = to.regs.clone();
          int[] from = convert(v, part.type).regs;
          if (to.type.struct != null) System.arraycopy(from, 0, regs, range(to.type, target.text())[0], from.length);
          else for (int i = 0; i < from.length; i++) regs[component(to.type, target.text().charAt(i))] = from[i];
          assign(target.kid(0), new Value(to.type, regs));
          return;
        }
        store(part.regs, convert(v, part.type).regs);
      }
      case "index" -> {
        Value to = value(target.kid(0));
        Type item = item(to.type);
        Value from = convert(v, item);
        int w = width(item), count = to.regs.length / w, at = scalar(value(target.kid(1)), 'i');
        Float known = constant.get(at);
        if (known != null) {
          store(index(to, new Value(INT, new int[]{at})).regs, from.regs);
          return;
        }
        int before = mask;
        for (int k = 0; k < count; k++) {
          int here = two(EQ, at, literal(k));
          mask = before < 0 ? here : two(AND, before, here);
          store(Arrays.copyOfRange(to.regs, k * w, (k + 1) * w), from.regs);
        }
        mask = before;
      }
      default -> throw error("cannot assign to this expression");
    }
  }

  private boolean fixed(Node index) { return constant.get(value(index).regs[0]) != null; }

  private Value binary(String op, Value a, Value b) {
    if (op.equals("==") || op.equals("!=")) {
      if (a.regs.length != b.regs.length) throw error("type mismatch: '" + op + "' cannot operate on '" + name(a.type) + "', '" + name(b.type) + "'");
      int all = -1;
      for (int i = 0; i < a.regs.length; i++) {
        int r = two(op.equals("==") ? EQ : NE, a.regs[i], b.regs[i]);
        all = all < 0 ? r : two(op.equals("==") ? AND : MAX, all, r);
      }
      return new Value(BOOL, new int[]{all});
    }
    if (op.equals("*") && (a.type.matrix() || b.type.matrix()) && !a.type.scalar() && !b.type.scalar()) return product(a, b);
    boolean ints = a.type.base == 'i' && b.type.base == 'i';
    Type wide = a.type.scalar() ? b.type : a.type;
    if (!a.type.scalar() && !b.type.scalar() && a.regs.length != b.regs.length || a.type.struct != null || b.type.struct != null)
      throw error("type mismatch: '" + op + "' cannot operate on '" + name(a.type) + "', '" + name(b.type) + "'");
    char base = ints ? 'i' : 'f';
    Kernel kernel;
    boolean flip = false;
    switch (op) {
      case "+" -> kernel = ADD;
      case "-" -> kernel = SUB;
      case "*" -> kernel = MUL;
      case "/" -> kernel = ints ? IDIV : DIV;
      case "%" -> kernel = IMOD;
      case "&" -> kernel = BITS_AND;
      case "|" -> kernel = BITS_OR;
      case "^" -> kernel = BITS_XOR;
      case "<<" -> kernel = LEFT;
      case ">>" -> kernel = RIGHT;
      case "<", ">" -> { kernel = LT; flip = op.equals(">"); base = 'b'; }
      case "<=", ">=" -> { kernel = LE; flip = op.equals(">="); base = 'b'; }
      case "&&" -> { kernel = AND; base = 'b'; }
      case "||" -> { kernel = MAX; base = 'b'; }
      case "^^" -> { kernel = NE; base = 'b'; }
      default -> throw unsupported("operator " + op);
    }
    return zip(new Type(base, wide.cols, wide.rows, 0, null), kernel, flip ? b : a, flip ? a : b);
  }

  private Value zip(Type t, Kernel kernel, Value a, Value b) {
    int[] regs = new int[Math.max(a.regs.length, b.regs.length)];
    if (a.regs.length != regs.length && a.regs.length != 1 || b.regs.length != regs.length && b.regs.length != 1)
      throw error("vector sizes differ");
    for (int i = 0; i < regs.length; i++) regs[i] = two(kernel, a.regs[i % a.regs.length], b.regs[i % b.regs.length]);
    return new Value(t, regs);
  }

  private Value zip(Kernel kernel, Value a, Value b) {
    Type wide = a.regs.length >= b.regs.length ? a.type : b.type;
    return zip(new Type(a.type.base == 'i' && b.type.base == 'i' ? 'i' : 'f', 1, wide.size(), 0, null), kernel, a, b);
  }

  private Value product(Value a, Value b) {
    // Vectors are a single row on the left and a single column on the right.
    int rows = a.type.matrix() ? a.type.rows : 1, inner = a.type.matrix() ? a.type.cols : a.type.rows;
    int cols = b.type.matrix() ? b.type.cols : 1;
    if (b.type.rows != inner) throw error("type mismatch: '*' cannot operate on '" + name(a.type) + "', '" + name(b.type) + "'");
    int[] regs = new int[rows * cols];
    for (int c = 0; c < cols; c++) for (int r = 0; r < rows; r++) {
      int sum = -1;
      for (int k = 0; k < inner; k++) {
        int term = two(MUL, a.regs[a.type.matrix() ? k * rows + r : k], b.regs[c * inner + k]);
        sum = sum < 0 ? term : two(ADD, sum, term);
      }
      regs[c * rows + r] = sum;
    }
    boolean vector = !a.type.matrix() || !b.type.matrix();
    return new Value(vector ? new Type('f', 1, regs.length, 0, null) : new Type('f', cols, rows, 0, null), regs);
  }

  private int sum(int[] a, int[] b) {
    if (a.length != b.length) throw error("vector sizes differ");
    int sum = -1;
    for (int i = 0; i < a.length; i++) {
      int term = two(MUL, a[i], b[i]);
      sum = sum < 0 ? term : two(ADD, sum, term);
    }
    return sum;
  }

  private Value number(double v) { return new Value(FLOAT, new int[]{literal((float) v)}); }
  private Value scalar(int r) { return new Value(FLOAT, new int[]{r}); }

  private Value sample(Node n) {
    if (!n.text().equals("eval") || !n.kid(0).kind().equals("id")) throw error("unknown method '" + n.text() + "'");
    int child = children.indexOf(n.kid(0).text());
    if (child < 0) throw error("unknown identifier '" + n.kid(0).text() + "'");
    List<Integer> all = new ArrayList<>();
    for (int i = 1; i < n.kids().size(); i++) for (int r : value(n.kid(i)).regs) all.add(r);
    int[] from = all.stream().mapToInt(i -> i).toArray(), to = new int[4];
    for (int i = 0; i < 4; i++) to[i] = register(false, false);
    emit(new ShaderProgram.Sample(child, from, to, mask));
    return new Value(new Type('f', 1, 4, 0, null), to);
  }

  private Value call(Node n) {
    String name = n.text();
    List<Value> a = new ArrayList<>();
    for (Node k : n.kids()) a.add(value(k));
    line = n.line();
    Type t = type(name);
    if (t != null) return construct(t, a);
    if (syntax.structs.containsKey(name)) {
      t = type(name, 0);
      int[] regs = new int[width(t)];
      int at = 0, i = 0;
      List<Name> fields = syntax.structs.get(name);
      if (fields.size() != a.size()) throw error("invalid arguments to '" + name + "' constructor");
      for (Name f : fields) for (int r : convert(a.get(i++), type(f.type(), f.array())).regs) regs[at++] = r;
      return new Value(t, regs);
    }
    List<Function> overloads = syntax.functions.get(name);
    if (overloads != null) {
      Function best = null;
      int cost = Integer.MAX_VALUE;
      for (Function f : overloads) {
        int c = cost(f, a);
        if (c < cost) { best = f; cost = c; }
      }
      if (best == null) throw error("no match for " + name);
      List<Value> args = new ArrayList<>();
      for (int i = 0; i < a.size(); i++) args.add(convert(a.get(i), type(best.args().get(i).type(), best.args().get(i).array())));
      Value result = inline(best, args);
      List<Value> back = outs;
      for (int i = 0; i < a.size(); i++) if (!best.modes().get(i).isEmpty()) assign(n.kid(i), back.get(i));
      return result;
    }
    return builtin(name, a);
  }

  private int cost(Function f, List<Value> a) {
    if (f.args().size() != a.size()) return Integer.MAX_VALUE;
    int cost = 0;
    for (int i = 0; i < a.size(); i++) {
      Type want = type(f.args().get(i).type(), f.args().get(i).array()), have = a.get(i).type;
      if (want.equals(have)) continue;
      if (have.base != 'i' || want.base != 'f' || have.rows != want.rows || have.cols != want.cols || have.count != want.count) return Integer.MAX_VALUE;
      cost++;
    }
    return cost;
  }

  private Value construct(Type t, List<Value> a) {
    if (a.size() == 1 && a.get(0).type.matrix() && t.matrix()) {
      Value m = a.get(0);
      int[] regs = new int[t.size()];
      for (int c = 0; c < t.cols; c++) for (int r = 0; r < t.rows; r++)
        regs[c * t.rows + r] = c < m.type.cols && r < m.type.rows ? m.regs[c * m.type.rows + r] : literal(c == r ? 1 : 0);
      return new Value(t, regs);
    }
    if (a.size() == 1 && a.get(0).type.scalar()) {
      int r = cast(a.get(0).regs[0], a.get(0).type.base, t.base);
      int[] regs = new int[t.size()];
      Arrays.fill(regs, r);
      if (t.matrix()) for (int c = 0; c < t.cols; c++) for (int k = 0; k < t.rows; k++) if (c != k) regs[c * t.rows + k] = literal(0);
      return new Value(t, regs);
    }
    int[] regs = new int[t.size()];
    int i = 0;
    for (Value v : a) for (int r : v.regs) {
      if (i == regs.length) throw error("invalid arguments to '" + name(t) + "' constructor (expected " + regs.length + " scalars)");
      regs[i++] = cast(r, v.type.base, t.base);
    }
    if (i != regs.length) throw error("invalid arguments to '" + name(t) + "' constructor (expected " + regs.length + " scalars, but found " + i + ")");
    return new Value(t, regs);
  }

  private int cast(int r, char from, char to) {
    if (from == to || to == 'f') return r;
    return one(to == 'b' ? TRUE : TRUNC, r);
  }

  private Value builtin(String name, List<Value> args) {
    int count = args.size();
    Value a = count > 0 ? args.get(0) : null, b = count > 1 ? args.get(1) : null, c = count > 2 ? args.get(2) : null;
    if (count == 0) throw error("unknown identifier '" + name + "'");
    if (a.type.struct != null || a.type.count > 0) throw error("no match for " + name);
    Kernel kernel = ShaderMath.named(name);
    if (kernel != null && count == 1)
      return each(new Type(name.equals("abs") || name.equals("sign") ? a.type.base : 'f', a.type.cols, a.type.rows, 0, null), a, r -> one(kernel, r));
    Type bools = new Type('b', 1, a.type.rows, 0, null);
    switch (name + count) {
      case "atan2" -> { return zip(ATAN2, a, b); }
      case "pow2" -> { return zip(POW, a, b); }
      case "min2" -> { return zip(MIN, a, b); }
      case "max2" -> { return zip(MAX, a, b); }
      case "mod2" -> { return binary("-", a, binary("*", b, builtin("floor", List.of(binary("/", convertFloat(a), b))))); }
      case "clamp3" -> { return zip(MIN, zip(MAX, a, b), c); }
      case "saturate1" -> { return zip(MIN, zip(MAX, a, number(0)), number(1)); }
      case "fract1" -> { return binary("-", a, each(a.type, a, r -> one(FLOOR, r))); }
      case "radians1" -> { return binary("*", a, number(Math.PI / 180)); }
      case "degrees1" -> { return binary("*", a, number(180 / Math.PI)); }
      case "mix3" -> {
        if (c.type.base == 'b') {
          int[] regs = new int[a.regs.length];
          for (int i = 0; i < regs.length; i++) regs[i] = select(c.regs[i % c.regs.length], b.regs[i], a.regs[i]);
          return new Value(a.type, regs);
        }
        return binary("+", a, binary("*", binary("-", b, a), c));
      }
      case "step2" -> { return zip(STEP, a, b); }
      case "smoothstep3" -> {
        Value t = builtin("saturate", List.of(binary("/", convertFloat(binary("-", c, a)), binary("-", b, a))));
        return binary("*", binary("*", t, t), binary("-", number(3), binary("*", number(2), t)));
      }
      case "dot2" -> { return scalar(sum(a.regs, b.regs)); }
      case "length1" -> { return scalar(a.regs.length == 1 ? one(ABS, a.regs[0]) : one(SQRT, sum(a.regs, a.regs))); }
      case "distance2" -> { return builtin("length", List.of(binary("-", a, b))); }
      case "normalize1" -> { return binary("/", convertFloat(a), builtin("length", List.of(a))); }
      case "cross2" -> {
        if (a.regs.length != 3 || b.regs.length != 3) throw error("no match for cross");
        int[] regs = new int[3];
        for (int i = 0; i < 3; i++) {
          int p = (i + 1) % 3, q = (i + 2) % 3;
          regs[i] = two(SUB, two(MUL, a.regs[p], b.regs[q]), two(MUL, a.regs[q], b.regs[p]));
        }
        return new Value(a.type, regs);
      }
      case "faceforward3" -> {
        int front = two(LT, sum(b.regs, c.regs), literal(0));
        return each(a.type, a, r -> select(front, r, two(SUB, literal(0), r)));
      }
      case "reflect2" -> { return binary("-", a, binary("*", b, binary("*", number(2), scalar(sum(b.regs, a.regs))))); }
      case "refract3" -> {
        Value d = scalar(sum(b.regs, a.regs));
        Value k = binary("-", number(1), binary("*", binary("*", c, c), binary("-", number(1), binary("*", d, d))));
        int real = two(LE, literal(0), k.regs[0]);
        Value root = scalar(one(SQRT, two(MAX, k.regs[0], literal(0))));
        Value v = binary("-", binary("*", a, c), binary("*", b, binary("+", binary("*", c, d), root)));
        return each(a.type, v, r -> select(real, r, literal(0)));
      }
      case "lessThan2" -> { return zip(bools, LT, a, b); }
      case "lessThanEqual2" -> { return zip(bools, LE, a, b); }
      case "greaterThan2" -> { return zip(bools, LT, b, a); }
      case "greaterThanEqual2" -> { return zip(bools, LE, b, a); }
      case "equal2" -> { return zip(bools, EQ, a, b); }
      case "notEqual2" -> { return zip(bools, NE, a, b); }
      case "not1" -> { return each(a.type, a, this::not); }
      case "any1", "all1" -> {
        int r = a.regs[0];
        for (int i = 1; i < a.regs.length; i++) r = two(name.equals("any") ? MAX : AND, r, a.regs[i]);
        return new Value(BOOL, new int[]{r});
      }
      case "matrixCompMult2" -> { return zip(a.type, MUL, a, b); }
      case "transpose1" -> {
        int[] regs = new int[a.regs.length];
        for (int x = 0; x < a.type.cols; x++) for (int y = 0; y < a.type.rows; y++) regs[y * a.type.cols + x] = a.regs[x * a.type.rows + y];
        return new Value(new Type('f', a.type.rows, a.type.cols, 0, null), regs);
      }
      case "determinant1" -> { return scalar(determinant(a.regs, a.type.rows)); }
      case "inverse1" -> { return inverse(a); }
      case "unpremul1" -> {
        Value rgb = binary("/", field(a, "rgb"), scalar(two(MAX, a.regs[3], literal(.0001f))));
        return new Value(a.type, new int[]{rgb.regs[0], rgb.regs[1], rgb.regs[2], a.regs[3]});
      }
      case "toLinearSrgb1" -> { return each(a.type, a, r -> one(LINEAR, r)); }
      case "fromLinearSrgb1" -> { return each(a.type, a, r -> one(ENCODED, r)); }
      default -> throw error("unknown identifier '" + name + "'");
    }
  }

  private static Value convertFloat(Value v) {
    return v.type.base != 'i' ? v : new Value(new Type('f', v.type.cols, v.type.rows, 0, null), v.regs);
  }

  private int minor(int[] m, int n, int col, int row) {
    int[] rest = new int[(n - 1) * (n - 1)];
    int i = 0;
    for (int c = 0; c < n; c++) for (int r = 0; r < n; r++) if (c != col && r != row) rest[i++] = m[c * n + r];
    return determinant(rest, n - 1);
  }

  private int determinant(int[] m, int n) {
    if (n == 1) return m[0];
    int sum = -1;
    for (int c = 0; c < n; c++) {
      int term = two(MUL, m[c * n], minor(m, n, c, 0));
      sum = sum < 0 ? term : two(c % 2 == 0 ? ADD : SUB, sum, term);
    }
    return sum;
  }

  private Value inverse(Value a) {
    int n = a.type.rows, scale = two(DIV, literal(1), determinant(a.regs, n));
    int[] regs = new int[n * n];
    for (int c = 0; c < n; c++) for (int r = 0; r < n; r++) {
      int cofactor = n == 1 ? literal(1) : minor(a.regs, n, r, c);
      if ((c + r) % 2 == 1) cofactor = two(SUB, literal(0), cofactor);
      regs[c * n + r] = two(MUL, cofactor, scale);
    }
    return new Value(a.type, regs);
  }
}
