package dev.apksim.art;

import dev.apksim.art.Resources.Value;
import dev.apksim.art.Vm.Obj;
import java.io.*;
import java.nio.*;
import java.util.*;

/** android.view.LayoutInflater, and the compiled XML that layouts, drawables, menus and animations come in. */
final class Layouts implements Hosts.Attached {
  static final String INFLATER = "Landroid/view/LayoutInflater;";
  private static final String ATTRS = "Landroid/util/AttributeSet;";
  private static final String VIEW = "Landroid/view/View;";
  private static final String CONTEXT = "Landroid/content/Context;";
  private final Vm vm;
  private final Obj peer;
  Obj context;
  private Object factory, factory2, filter;
  private boolean installed;

  Layouts(Vm vm, Obj peer) {
    this.vm = vm;
    this.peer = peer;
  }
  @Override public Obj peer() { return peer; }

  /** The inflater a context answers with. An app's own wrapper may override that: AppCompat's makes one for its theme. */
  static Obj from(Vm vm, Obj context) {
    if (context == null) throw new Vm.Thrown(new NullPointerException("layout inflater context"));
    Object made = vm.call(context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "layout_inflater");
    if (made == null) throw new Vm.Thrown(new AssertionError("LayoutInflater not found."));
    return (Obj) made;
  }
  /** The platform's inflater for a context. One with a theme over another's starts with the factories of that one, and a plain wrapper has none of its own. */
  static Obj own(Vm vm, Obj context) {
    synchronized (context) {
      if (context.fields == null) context.fields = new HashMap<>();
      if (context.fields.get("@layout_inflater") instanceof Obj made) return made;
      Obj base = vm.isInstance(context, Contexts.WRAPPER) ? (Obj) vm.call(context, "getBaseContext", "()" + CONTEXT) : null;
      Obj below = base == null || base == context ? null : (Obj) vm.callStatic(INFLATER, "from", "(" + CONTEXT + ")" + INFLATER, base);
      Obj own = below == null ? make(vm, context, null) : !vm.isInstance(context, Contexts.THEMED) ? below
          : (Obj) vm.call(below, "cloneInContext", "(" + CONTEXT + ")" + INFLATER, context);
      context.fields.put("@layout_inflater", own);
      return own;
    }
  }
  private static Obj make(Vm vm, Obj context, Layouts from) {
    Obj out = new Peer(vm, SystemManagers.INFLATER);
    Layouts made = new Layouts(vm, out);
    out.data = made;
    if (from != null) made.init(from, context); else made.init(context);
    return out;
  }

  void init(Obj context) { this.context = context; }
  void init(Layouts original, Obj context) {
    this.context = context;
    factory = original.factory;
    factory2 = original.factory2;
    filter = original.filter;
    owner = original.owner;
  }

  Object owner; // a fragment's factory for the tags no other factory takes, in place of the activity's
  Obj cloneInContext(Obj context) { return make(vm, context, this); }
  Obj getContext() { return context; }
  Object getFactory() { return factory; }
  Object getFactory2() { return factory2; }
  Object getFilter() { return filter; }
  void setFilter(Object v) { filter = v; }
  private static final String ONE = "(Ljava/lang/String;" + CONTEXT + ATTRS + ")" + VIEW, TWO = "(" + VIEW + "Ljava/lang/String;" + CONTEXT + ATTRS + ")" + VIEW;
  void setFactory(Object v) { install(v); factory = factory == null ? v : merged(v, null); }
  void setFactory2(Object v) { install(v); factory = factory2 = factory == null ? v : merged(v, v); }
  /** An inflater cloned from one with a factory asks its own first, then the one of the original. */
  private Object merged(Object one, Object two) {
    Object old = factory, old2 = factory2;
    return Guest.callback("Landroid/view/LayoutInflater$Factory2;", (n, a) -> {
      if (!n.equals("onCreateView")) return null;
      boolean full = a.length == 4;
      Object[] three = full ? java.util.Arrays.copyOfRange(a, 1, 4) : a;
      Object made = full && two != null ? vm.call(two, "onCreateView", TWO, a) : vm.call(one, "onCreateView", ONE, three);
      if (made != null) return made;
      return full && old2 != null ? vm.call(old2, "onCreateView", TWO, a) : vm.call(old, "onCreateView", ONE, three);
    });
  }
  private void install(Object v) {
    if (installed) throw new Vm.Thrown(new IllegalStateException("A factory has already been set on this LayoutInflater"));
    if (v == null) throw new Vm.Thrown(new NullPointerException("Given factory can not be null"));
    installed = true;
  }

  View inflate(int id, View root) { return inflate(id, root, root != null); }
  View inflate(int id, View root, boolean attach) { return inflate(read(vm, id), root, attach, id); }
  View inflate(Obj parser, View root) { return inflate(parser, root, root != null); }
  View inflate(Obj parser, View root, boolean attach) {
    if (!(parser.data instanceof Pull p)) throw new UnsupportedOperationException(INFLATER + ".inflate from a parser of text");
    return inflate(p.take(), root, attach, 0);
  }
  /** As the guest calls it, with guest objects. */
  @Hosts.Internal Obj inflate(int id, Obj root, boolean attach) { return inflate(id, root == null ? null : (View) root.data, attach).peer; }

  private View inflate(Tag tag, View root, boolean attach, int layoutId) {
    int[] budget = {8192};
    if (tag.name.equals("merge")) {
      if (root == null || !attach) throw error("<merge /> can be used only with a valid ViewGroup root and attachToRoot=true");
      children(root, tag, context, budget, 0, layoutId);
      return root;
    }
    View made = create(root, tag, context, false, layoutId);
    Lp lp = null;
    if (root != null) {
      lp = params(root, tag.attrs);
      if (!attach) ((Widget) made).setLayoutParams(lp);
    }
    children(made, tag, (Obj) made.context, budget, 0, layoutId);
    if (root != null && attach) add(root, made, lp);
    return root == null || !attach ? made : root;
  }

  private Lp params(View parent, Attributes attrs) {
    Object lp = vm.call(parent.peer, "generateLayoutParams", "(" + ATTRS + ")" + Group.PARAMS, set(attrs));
    if (lp == null) throw new Vm.Thrown(new NullPointerException("generateLayoutParams returned null"));
    return (Lp) ((Obj) lp).data;
  }
  private void add(View parent, View child, Lp lp) { vm.call(parent.peer, "addView", "(" + VIEW + Group.PARAMS + ")V", child.peer, lp.peer); }
  private Obj set(Attributes attrs) {
    Obj out = vm.allocate(ATTRS);
    out.data = attrs;
    return out;
  }
  private Vm.Thrown error(String text) { return Platform.error(vm, "Landroid/view/InflateException;", text); }

  private void children(View parent, Tag tag, Obj context, int[] budget, int depth, int layoutId) {
    if (depth >= 128) throw new IllegalArgumentException("layout expansion limit");
    boolean focus = false;
    for (Tag child : tag.children) {
      if (--budget[0] < 0) throw new IllegalArgumentException("layout expansion limit");
      switch (child.name) {
        case "requestFocus" -> focus = true;
        case "tag" -> {
          Attrs a = Attrs.tag(vm, context, child);
          vm.call(parent.peer, "setTag", "(ILjava/lang/Object;)V", a.res(A.id, 0), a.text(A.value));
        }
        case "include" -> include(parent, child, context, budget, depth);
        case "merge" -> throw error("<merge /> must be the root element");
        default -> {
          View made = create(parent, child, context, false, layoutId);
          Lp lp = params(parent, child.attrs);
          children(made, child, (Obj) made.context, budget, depth + 1, layoutId);
          add(parent, made, lp);
        }
      }
    }
    if (focus) vm.call(parent.peer, "restoreDefaultFocus", "()Z");
    vm.call(parent.peer, "onFinishInflate", "()V");
  }

  /** The named layout in place of the tag. The tag's id, visibility and layout attributes win over those of its root. */
  private void include(View parent, Tag tag, Obj context, int[] budget, int depth) {
    Attrs a = Attrs.tag(vm, context, tag);
    int theme = a.res(A.theme, 0);
    if (theme != 0) context = Guest.themed(vm, context, theme);
    Attr named = tag.attrs.byName("layout");
    int layout = 0;
    if (named != null) {
      Value v = named.value.type() == 2 ? Themes.of(vm, context).attribute(vm.resources, named.value.data()) : named.value;
      if (v != null && v.type() == 1) layout = v.data();
    }
    if (layout == 0) throw error("You must specify a valid layout reference. The layout ID " + (named == null ? null : named.string()) + " is not valid.");
    Tag root = read(vm, layout);
    if (root.name.equals("merge")) {
      for (Tag child : root.children) if (child.name.equals("requestFocus")) { vm.call(parent.peer, "requestFocus", "()Z"); }
      children(parent, new Tag("merge", root.attrs, root.children, root.content, root.line), context, budget, depth + 1, layout);
      return;
    }
    View made = create(parent, root, context, theme != 0, layout);
    Lp lp = params(parent, tag.attrs.byName("layout_width") != null && tag.attrs.byName("layout_height") != null ? tag.attrs : root.attrs);
    children(made, root, (Obj) made.context, budget, depth + 1, layout);
    int id = a.res(A.id, -1);
    if (id != -1) vm.call(made.peer, "setId", "(I)V", id);
    int visibility = a.i(A.visibility, -1);
    if (visibility >= 0) vm.call(made.peer, "setVisibility", "(I)V", visibility * 4);
    add(parent, made, lp);
  }

  private View create(View parent, Tag tag, Obj context, boolean themed, int layoutId) {
    String name = tag.name;
    if (name.equals("view")) {
      Attr type = tag.attrs.byName("class");
      if (type == null) throw error("<view> needs a class attribute");
      name = type.string();
    }
    if (!themed) {
      int theme = Attrs.tag(vm, context, tag).res(A.theme, 0);
      if (theme != 0) context = Guest.themed(vm, context, theme);
    }
    Obj attrs = set(tag.attrs), up = parent == null ? null : parent.peer;
    Object made = null;
    String two = "(" + VIEW + "Ljava/lang/String;" + CONTEXT + ATTRS + ")" + VIEW, one = "(Ljava/lang/String;" + CONTEXT + ATTRS + ")" + VIEW;
    if (factory2 != null) made = vm.call(factory2, "onCreateView", two, up, name, context, attrs);
    else if (factory != null) made = vm.call(factory, "onCreateView", one, name, context, attrs);
    if (made == null) { // the activity looks at every tag that no factory took, and makes <fragment>
      Screen screen = Launches.screen(this.context);
      if (owner != null) made = vm.call(owner, "onCreateView", two, up, name, context, attrs);
      else if (screen != null) made = vm.call(screen.activity, "onCreateView", two, up, name, context, attrs);
    }
    if (made == null) {
      Obj before = this.context;
      this.context = context;
      try {
        made = name.indexOf('.') >= 0 ? createView(name, null, attrs)
            : peer.type.equals(INFLATER) ? onCreateView(name, attrs) : vm.call(peer, "onCreateView", "(" + VIEW + "Ljava/lang/String;" + ATTRS + ")" + VIEW, up, name, attrs);
      } finally { this.context = before; }
    }
    if (made instanceof View v) {
      recordProvenance(v, tag, layoutId);
      return v;
    }
    if (made == null || !(((Obj) made).data instanceof View v)) throw new UnsupportedOperationException("view <" + name + ">");
    recordProvenance(v, tag, layoutId);
    return v;
  }

  private void recordProvenance(View v, Tag tag, int layoutId) {
    if (layoutId != 0 && v.sourceLayout == 0) v.sourceLayout = layoutId;
    if (!vm.framework.recordAttributes || tag.attrs == null || tag.attrs.items.isEmpty()) return;
    Map<String, String> recorded = new LinkedHashMap<>();
    for (Attr a : tag.attrs.items) {
      if (a.name == null) continue;
      String val = a.string();
      if (a.value.type() == 1 && a.value.data() != 0) {
        String name = resourceName(a.value.data());
        if (name != null) val = "@" + name;
      } else if ((a.name.equals("layout_width") || a.name.equals("layout_height")) && a.value.type() == 0x10) {
        if (a.value.data() == -1) val = "match_parent";
        else if (a.value.data() == -2) val = "wrap_content";
      }
      if (val != null) recorded.put(a.name, val);
    }
    v.xmlAttributes = recorded;
  }

  private String resourceName(int id) {
    if (id >>> 24 == 0 || (id & 0xff0000) == 0) return null;
    try { return (String) vm.resources.lookup(null, "getResourceName(I)Ljava/lang/String;", new Object[]{id}); }
    catch (Vm.Thrown ignored) { return null; }
  }

  private static final String[] PLACES = {"android.widget.", "android.webkit.", "android.app.", "android.view."};
  View onCreateView(View parent, String name, Obj attrs) { return (View) ((Obj) vm.call(peer, "onCreateView", "(Ljava/lang/String;" + ATTRS + ")" + VIEW, name, attrs)).data; }
  View onCreateView(Obj context, View parent, String name, Obj attrs) { return onCreateView(parent, name, attrs); }
  View onCreateView(String name, Obj attrs) {
    for (String place : PLACES) if (Hierarchy.type("L" + (place + name).replace('.', '/') + ";") != null) return createView(name, place, attrs);
    throw error("Binary XML file: Error inflating class " + name);
  }
  View createView(String name, String prefix, Obj attrs) { return createView(context, name, prefix, attrs); }
  View createView(Obj context, String name, String prefix, Obj attrs) {
    String full = prefix == null ? name : prefix + name, type = "L" + full.replace('.', '/') + ";";
    View inner = full.startsWith("com.android.internal.") ? AlertLayouts.make(vm, full, context, attrs) : null;
    if (inner != null) return inner;
    if (Kit.code(type) ? vm.definition(type) == null : Hierarchy.type(type) == null) {
      Vm.Thrown wrong = error("Binary XML file: Error inflating class " + full);
      vm.call(wrong.value, "initCause", "(Ljava/lang/Throwable;)Ljava/lang/Throwable;", new ClassNotFoundException(full));
      throw wrong;
    }
    if (filter != null && (int) vm.call(filter, "onLoadClass", "(Ljava/lang/Class;)Z", vm.classObject(type)) == 0)
      throw error("Binary XML file: Class not allowed to be inflated " + full);
    Obj made = vm.allocate(type);
    vm.call(made, "<init>", "(" + CONTEXT + ATTRS + ")V", context, attrs);
    if (!(made.data instanceof View v)) throw new UnsupportedOperationException("view <" + full + ">");
    return v;
  }

  record Attr(String namespace, String name, int id, Value value, String literal) {
    String string() {
      return switch (value.type()) {
        case 1 -> "@" + value.data();
        case 2 -> "?" + value.data();
        case 3 -> literal;
        default -> Resources.coerce(value);
      };
    }
  }

  static final class Attributes {
    final List<Attr> items = new ArrayList<>();
    Attr byName(String name) {
      for (Attr a : items) if (a.name.equals(name)) return a;
      return null;
    }
    Value get(int id) {
      for (Attr a : items) if (a.id == id) return a.value;
      return null;
    }
    String text(int id) {
      for (Attr a : items) if (a.id == id) return a.literal;
      return null;
    }
    int ref(String name, int fallback) {
      Attr a = byName(name);
      return a != null && a.value.type() == 1 ? a.value.data() : fallback;
    }

    Object invoke(String method, Object[] args) {
      String key = method.substring(0, method.indexOf('('));
      switch (key) {
        case "getAttributeCount": return items.size();
        case "getPositionDescription": return "Binary XML";
        case "getIdAttributeResourceValue": return ref("id", (int) args[0]);
        case "getStyleAttribute": return ref("style", 0);
        case "getIdAttribute": case "getClassAttribute": {
          Attr a = byName(key.equals("getIdAttribute") ? "id" : "class");
          return a == null ? null : a.string();
        }
      }
      Attr a = null;
      if (args[0] instanceof Integer index) a = items.get(index);
      else for (Attr item : items)
        if (item.name.equals(args[1]) && Objects.equals(item.namespace, args[0])) { a = item; break; }
      if (a == null) return key.equals("getAttributeValue") ? null : args[args.length - 1];
      return switch (key) {
        case "getAttributeName" -> a.name;
        case "getAttributeNamespace" -> a.namespace == null ? "" : a.namespace;
        case "getAttributeNameResource" -> a.id;
        case "getAttributeValue" -> a.string();
        case "getAttributeResourceValue" -> a.value.type() == 1 ? a.value.data() : args[args.length - 1];
        case "getAttributeBooleanValue" -> a.value.data() == 0 ? 0 : 1;
        case "getAttributeIntValue", "getAttributeUnsignedIntValue", "getAttributeFloatValue" -> a.value.data();
        case "getAttributeListValue" -> {
          List<?> options = Arrays.asList((Object[]) args[args.length - 2]);
          yield a.value.type() != 3 ? a.value.data() : options.indexOf(a.literal) >= 0 ? options.indexOf(a.literal) : args[args.length - 1];
        }
        default -> throw new UnsupportedOperationException(ATTRS + "." + method);
      };
    }
  }

  static final String PARSER = "Landroid/content/res/XmlResourceParser;";

  static final class Pull {
    private record Event(int kind, int depth, Tag tag, String text) { Event(int kind, int depth, Tag tag) { this(kind, depth, tag, null); } }
    private Vm vm;
    private final List<Event> events = new ArrayList<>();
    private int index;
    private void visit(Tag node, int depth) {
      events.add(new Event(2, depth, node));
      for (Object part : node.content) if (part instanceof Tag child) visit(child, depth + 1); else events.add(new Event(4, depth, node, (String) part));
      events.add(new Event(3, depth, node));
    }
    static Obj open(Vm vm, int id) { return over(vm, read(vm, id)); }
    /** A parser that has yet to reach the first tag. */
    static Obj over(Vm vm, Tag root) {
      Pull p = new Pull();
      p.vm = vm;
      for (int i = 0; i < 2; i++) p.events.add(new Event(0, 0, null)); // the first next() answers START_DOCUMENT again
      p.visit(root, 1);
      p.events.add(new Event(1, 0, null));
      Obj result = vm.allocate(PARSER);
      result.data = p;
      return result;
    }
    /** The element under the parser with everything inside, leaving the parser at its end tag. */
    Tag take() {
      while (events.get(index).kind == 0) index++;
      Event start = events.get(index);
      if (start.kind != 2) throw new Vm.Thrown(new IllegalArgumentException("No start tag found"));
      while (events.get(index).kind != 3 || events.get(index).tag != start.tag) index++;
      return start.tag;
    }
    Attributes attributes() {
      Event e = events.get(index);
      return e.kind == 2 ? e.tag.attrs : null;
    }
    private static final String NAMESPACES = "http://xmlpull.org/v1/doc/features.html#process-namespaces", ATTRIBUTES = "http://xmlpull.org/v1/doc/features.html#report-namespace-prefixes";
    private Vm.Thrown fail(String why) { return Platform.error(vm, "Lorg/xmlpull/v1/XmlPullParserException;", "Binary XML event " + index + ": " + why); }
    Object call(String method, Object[] args) {
      Event e = events.get(index);
      switch (method) {
        case "close()V":
          events.clear();
          events.add(new Event(1, 0, null));
          index = 0;
          return null;
        case "getName()Ljava/lang/String;": return e.kind == 4 || e.tag == null ? null : e.tag.name;
        case "getText()Ljava/lang/String;": return e.text;
        case "getTextCharacters([I)[C":
          if (e.text == null) return null;
          ((int[]) args[0])[0] = 0;
          ((int[]) args[0])[1] = e.text.length();
          return e.text.toCharArray();
        case "nextText()Ljava/lang/String;": {
          if (e.kind != 2) throw fail("parser must be on START_TAG to read next text");
          Event next = events.get(++index);
          if (next.kind == 3) return "";
          if (next.kind != 4) throw fail("parser must be on START_TAG or TEXT to read text");
          if (events.get(++index).kind != 3) throw fail("event TEXT it must be immediately followed by END_TAG");
          return next.text;
        }
        case "nextTag()I":
          do index = Math.min(index + 1, events.size() - 1); while (events.get(index).kind == 4 && events.get(index).text.isBlank());
          if (events.get(index).kind != 2 && events.get(index).kind != 3) throw fail("expected start or end tag");
          return events.get(index).kind;
        case "require(ILjava/lang/String;Ljava/lang/String;)V":
          if (e.kind != (int) args[0] || args[1] != null && !args[1].equals("") || args[2] != null && !args[2].equals(e.tag == null ? null : e.tag.name))
            throw fail("expected " + List.of("START_DOCUMENT", "END_DOCUMENT", "START_TAG", "END_TAG", "TEXT").get((int) args[0]) + " " + args[2]);
          return null;
        case "isEmptyElementTag()Z": return 0; // a compiled document does not tell
        case "isWhitespace()Z": return 0;
        case "getNamespace()Ljava/lang/String;": return "";
        case "getInputEncoding()Ljava/lang/String;": case "getProperty(Ljava/lang/String;)Ljava/lang/Object;": return null;
        case "getLineNumber()I": return e.tag == null ? -1 : e.tag.line;
        case "getColumnNumber()I": return -1;
        case "getAttributePrefix(I)Ljava/lang/String;": throw new Vm.Thrown(new RuntimeException("getAttributePrefix not supported"));
        case "getAttributeType(I)Ljava/lang/String;": return "CDATA";
        case "isAttributeDefault(I)Z": return 0;
        case "getFeature(Ljava/lang/String;)Z": return NAMESPACES.equals(args[0]) || ATTRIBUTES.equals(args[0]) ? 1 : 0;
        case "setFeature(Ljava/lang/String;Z)V":
          if ((NAMESPACES.equals(args[0]) || ATTRIBUTES.equals(args[0])) && (int) args[1] != 0) return null;
          throw fail("Unsupported feature: " + args[0]);
        case "getEventType()I": return e.kind;
        case "getDepth()I": return e.depth;
        case "getAttributeCount()I": return e.kind == 2 ? e.tag.attrs.items.size() : -1;
        case "next()I": case "nextToken()I":
          if (index < events.size() - 1) index++;
          return events.get(index).kind;
        case "getPositionDescription()Ljava/lang/String;": return "Binary XML event " + index;
        default:
          if (e.kind == 2) return e.tag.attrs.invoke(method, args);
          throw new UnsupportedOperationException(PARSER + "." + method);
      }
    }
  }

  /** An element with the elements in it, and with those and the text between them in order. */
  record Tag(String name, Attributes attrs, List<Tag> children, List<Object> content, int line) {
    Tag(String name, Attributes attrs, List<Tag> children) { this(name, attrs, children, List.copyOf(children), -1); }
  }

  // A single layout only. Decode the values actually referenced by tags, keeping the local
  // string pool independent of the APK-wide resource pool. Cap both nesting and include expansion.
  private static final class Parser {
    final ByteBuffer b;
    final Map<Integer, String> strings = new HashMap<>();
    int pool, map, mapCount;
    int budget;
    Parser(byte[] data) {
      b = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN);
      budget = data.length * 2 + 65536;
    }
    int u16(int at) { return Short.toUnsignedInt(b.getShort(at)); }
    String string(int i) {
      if (i == -1) return null;
      return strings.computeIfAbsent(i, index -> {
        String result = Resources.string(b, pool, index);
        if ((budget -= result.length()) < 0) throw new IllegalArgumentException("excessive XML strings");
        return result;
      });
    }
    Tag parse() {
      if (u16(0) != 3 || u16(2) != 8 || b.getInt(4) != b.limit()) throw new IllegalArgumentException("invalid binary XML");
      Tag root = null;
      Deque<Tag> stack = new ArrayDeque<>();
      int remaining = 8192;
      for (int at = 8; at < b.limit();) {
        int size = b.getInt(at + 4);
        if (size < 8 || size > b.limit() - at) throw new IllegalArgumentException("invalid XML chunk");
        switch (u16(at)) {
          case 1 -> pool = at;
          case 0x180 -> { map = at + 8; mapCount = (size - 8) / 4; }
          case 0x102 -> {
            int base = at + 16 + u16(at + 24), stride = u16(at + 26), count = u16(at + 28);
            if (base < at + 36 || stride < 20 || count > (at + size - base) / stride || stack.size() >= 128
                || --remaining < 0 || count > 1024) throw new IllegalArgumentException("invalid XML attributes");
            Attributes set = new Attributes();
            for (int i = 0; i < count; i++) {
              int p = base + i * stride, name = b.getInt(p + 4);
              int id = name >= 0 && name < mapCount ? b.getInt(map + 4 * name) : 0;
              Value value = new Value(b.get(p + 15) & 255, b.getInt(p + 16));
              set.items.add(new Attr(string(b.getInt(p)), string(name), id, value,
                  value.type() == 3 ? string(value.data()) : null));
            }
            Tag tag = new Tag(string(b.getInt(at + 20)), set, new ArrayList<>(), new ArrayList<>(), b.getInt(at + 8));
            if (!stack.isEmpty()) { stack.peek().children.add(tag); stack.peek().content.add(tag); }
            else if (root == null) root = tag;
            else throw new IllegalArgumentException("multiple XML roots");
            stack.push(tag);
          }
          case 0x104 -> { if (!stack.isEmpty()) stack.peek().content.add(string(b.getInt(at + 16))); }
          case 0x103 -> {
            if (stack.isEmpty() || !stack.pop().name.equals(string(b.getInt(at + 20))))
              throw new IllegalArgumentException("mismatched XML end tag");
          }
        }
        at += size;
      }
      if (root == null || !stack.isEmpty()) throw new IllegalArgumentException("incomplete XML");
      return root;
    }
  }

  /** Any other file of binary XML, such as a manifest. */
  static Tag read(byte[] xml) { return new Parser(xml).parse(); }

  static Tag read(Vm vm, int id) {
    String path = vm.resources.text(id);
    if (!path.startsWith("res/")) throw new IllegalArgumentException("invalid layout path");
    try (InputStream stream = vm.resources.file(id)) {
      if (stream == null) throw new IllegalArgumentException("missing " + path);
      return new Parser(stream.readAllBytes()).parse();
    } catch (IOException e) { throw new Vm.Thrown(e); }
  }
}
