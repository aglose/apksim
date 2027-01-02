package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.prefs.AbstractPreferences;
import java.util.prefs.Preferences;
import javax.xml.XMLConstants;
import javax.xml.parsers.*;
import javax.xml.transform.TransformerFactory;
import javax.xml.transform.dom.DOMResult;
import javax.xml.transform.sax.SAXSource;
import javax.xml.transform.stream.StreamResult;
import javax.xml.transform.stream.StreamSource;
import javax.xml.xpath.XPath;
import javax.xml.xpath.XPathExpression;
import org.apache.harmony.xml.dom.DocumentImpl;
import org.apache.harmony.xml.parsers.DocumentBuilderFactoryImpl;
import org.apache.harmony.xml.parsers.SAXParserFactoryImpl;
import org.w3c.dom.Node;

/**
 * Library calls that open a file or a resource by name on their own: printers and scanners over a file, XML
 * documents, resource bundles and preferences. Each gets a stream of the guest's file instead.
 */
final class GuestDocuments {
  private static final String STRING = "Ljava/lang/String;", FILE = "Ljava/io/File;", CHARSET = "Ljava/nio/charset/Charset;",
      LOCALE = "Ljava/util/Locale;", IN = "Ljava/io/InputStream;", OUT = "Ljava/io/OutputStream;";

  private static String path(Vm vm, Object file) {
    return file instanceof String s ? s : vm.storage.pathOf(Objects.requireNonNull(file));
  }

  /** Redirects a constructor over a file name or File to the same class's constructor over a stream. */
  private static void stream(HostHooks.Table t, String owner, String more, boolean output) {
    for (String file : output ? new String[]{STRING, FILE} : new String[]{FILE}) {
      Core.Op[] library = new Core.Op[1];
      t.on(owner, "<init>(" + file + more + ")V", (vm, self, a) -> {
        // Writers over a stream take no default charset where the file constructors use UTF-8.
        if (library[0] == null) library[0] = Core.library(HostApi.type(owner), owner, "<init>",
            "(" + (output ? OUT : IN) + (owner.equals("Ljava/io/PrintStream;") && !more.isEmpty() ? "Z" : "") + more + ")V");
        Object[] args = a.clone();
        args[0] = output ? vm.storage.create(path(vm, a[0])) : vm.storage.open(path(vm, a[0]));
        if (owner.equals("Ljava/io/PrintStream;") && a.length == 2) args = new Object[]{args[0], 0, a[1]};
        if (owner.equals("Ljava/io/PrintWriter;")) {
          Object charset = a.length < 2 ? StandardCharsets.UTF_8 : a[1];
          Writer w = charset instanceof String name ? new OutputStreamWriter((OutputStream) args[0], name)
              : new OutputStreamWriter((OutputStream) args[0], (java.nio.charset.Charset) charset);
          WRITER.call(vm, self, new Object[]{new BufferedWriter(w)});
          return null;
        }
        return library[0].call(vm, self, args);
      });
    }
  }
  private static final Core.Op WRITER = Core.library(PrintWriter.class, "Ljava/io/PrintWriter;", "<init>", "(Ljava/io/Writer;)V");

  /** Preferences of this run, never the host user's. */
  private static final class Memory extends AbstractPreferences {
    private final Map<String, String> values = new HashMap<>();
    private final Map<String, Memory> nodes = new HashMap<>();
    Memory(AbstractPreferences parent, String name) { super(parent, name); }
    @Override protected void putSpi(String key, String value) { values.put(key, value); }
    @Override protected String getSpi(String key) { return values.get(key); }
    @Override protected void removeSpi(String key) { values.remove(key); }
    @Override protected void removeNodeSpi() { if (parent() instanceof Memory m) m.nodes.remove(name()); }
    @Override protected String[] keysSpi() { return values.keySet().toArray(String[]::new); }
    @Override protected String[] childrenNamesSpi() { return nodes.keySet().toArray(String[]::new); }
    @Override protected AbstractPreferences childSpi(String name) { return nodes.computeIfAbsent(name, n -> new Memory(this, n)); }
    @Override protected void syncSpi() {}
    @Override protected void flushSpi() {}
  }
  private final Preferences user = new Memory(null, ""), system = new Memory(null, "");
  private static GuestDocuments of(Vm vm) { return vm.state(GuestDocuments.class, v -> new GuestDocuments()); }
  private static Preferences node(Vm vm, Preferences root, Object type) {
    String name = vm.binaryName(((Vm.Type) type).descriptor());
    int dot = name.lastIndexOf('.');
    return root.node("/" + (dot < 0 ? "<unnamed>" : name.substring(0, dot).replace('.', '/')));
  }

  /** A .properties file of the APK. Missing keys come from the less specific bundle. */
  private static final class Bundle extends ResourceBundle {
    private final Map<String, Object> values = new HashMap<>();
    private final Locale locale;
    Bundle(Properties p, Locale locale, ResourceBundle parent) {
      p.forEach((k, v) -> values.put((String) k, v));
      this.locale = locale;
      this.parent = parent;
    }
    @Override protected Object handleGetObject(String key) { return values.get(Objects.requireNonNull(key)); }
    @Override public Enumeration<String> getKeys() {
      Set<String> all = new LinkedHashSet<>(values.keySet());
      if (parent != null) all.addAll(Collections.list(parent.getKeys()));
      return Collections.enumeration(all);
    }
    @Override public Locale getLocale() { return locale; }
  }

  private static final String CONTROL = "Ljava/util/ResourceBundle$Control;", BUNDLE = "Ljava/util/ResourceBundle;";

  /** What a control does unless the app overrides it: a class or a properties file of the APK. */
  private static Object newBundle(Vm vm, Object control, Object name, Object locale, String format) throws IOException {
    String full = (String) vm.call(control, "toBundleName", "(" + STRING + LOCALE + ")" + STRING, name, locale);
    if (format.equals("java.class")) {
      String type = "L" + full.replace('.', '/') + ";";
      return vm.definition(type) == null ? null : vm.construct(type);
    }
    if (!format.equals("java.properties")) throw new IllegalArgumentException("unknown format: " + format);
    try (InputStream in = vm.resources.classResource(full.replace('.', '/') + ".properties")) {
      return in == null ? null : new PropertyResourceBundle(new InputStreamReader(in, StandardCharsets.UTF_8));
    }
  }

  /** The search that an app steers with a control of its own. Nothing is cached, which such a control may also ask for. */
  private static Object bundle(Vm vm, String name, Object wanted, Object loader, Object control) {
    Objects.requireNonNull(name);
    List<?> formats = (List<?>) vm.bridge.toHost(vm.call(control, "getFormats", "(" + STRING + ")Ljava/util/List;", name), List.class);
    Object base = null;
    for (Object start = Objects.requireNonNull(wanted); start != null; ) {
      List<?> places = (List<?>) vm.bridge.toHost(vm.call(control, "getCandidateLocales", "(" + STRING + LOCALE + ")Ljava/util/List;", name, start), List.class);
      Object found = null;
      boolean specific = false;
      for (int i = places.size() - 1; i >= 0; i--) for (Object format : formats) {
        Object next = vm.call(control, "newBundle", "(" + STRING + LOCALE + STRING + "Ljava/lang/ClassLoader;Z)" + BUNDLE, name, places.get(i), format, loader, 0);
        if (next == null) continue;
        Locale place = (Locale) vm.bridge.toHost(places.get(i), Locale.class);
        if (vm.bridge.toHost(next, ResourceBundle.class) instanceof PropertyResourceBundle p) {
          Properties all = new Properties();
          for (String key : p.keySet()) all.put(key, p.getObject(key));
          next = new Bundle(all, place, found == null ? null : (ResourceBundle) vm.bridge.toHost(found, ResourceBundle.class));
        } else if (found != null) vm.call(next, "setParent", "(" + BUNDLE + ")V", found);
        found = next;
        specific |= !place.equals(Locale.ROOT);
        break;
      }
      if (specific) return found;
      if (found != null && base == null) base = found; // the plain one serves if the other languages have none either
      start = vm.call(control, "getFallbackLocale", "(" + STRING + LOCALE + ")" + LOCALE, name, start);
    }
    if (base == null) throw new MissingResourceException("Can't find bundle for base name " + name + ", locale " + wanted, name + "_" + wanted, "");
    return base;
  }

  private static ResourceBundle bundle(Vm vm, String name, Locale wanted) throws IOException {
    ResourceBundle found = null;
    for (Locale start : List.of(wanted, vm.system.locale())) {
      List<Locale> places = ResourceBundle.Control.getControl(ResourceBundle.Control.FORMAT_DEFAULT).getCandidateLocales(name, start);
      boolean specific = false;
      for (int i = places.size() - 1; i >= 0; i--) {
        Locale place = places.get(i);
        String full = place.equals(Locale.ROOT) ? name : name + "_" + place;
        String type = "L" + full.replace('.', '/') + ";";
        ResourceBundle next = null;
        if (vm.definition(type) != null) next = (ResourceBundle) vm.bridge.toHost(vm.construct(type), ResourceBundle.class);
        else try (InputStream in = vm.resources.classResource(full.replace('.', '/') + ".properties")) {
          if (in != null) {
            Properties p = new Properties();
            // Java 9 and Android read UTF-8.
            p.load(new InputStreamReader(in, StandardCharsets.UTF_8));
            next = new Bundle(p, place, found);
          }
        }
        if (next != null) { found = next; specific |= !place.equals(Locale.ROOT); }
      }
      if (specific) break;
    }
    if (found == null) throw new MissingResourceException("Can't find resource for bundle '" + name + "_" + wanted + "', key ''", name + "_" + wanted, "");
    return found;
  }

  static void install(HostHooks.Table t) {
    String writer = "Ljava/io/PrintWriter;", print = "Ljava/io/PrintStream;", formatter = "Ljava/util/Formatter;", scanner = "Ljava/util/Scanner;";
    for (String more : new String[]{"", STRING, CHARSET}) {
      stream(t, writer, more, true);
      stream(t, print, more, true);
    }
    for (String more : new String[]{"", STRING, STRING + LOCALE, CHARSET + LOCALE}) stream(t, formatter, more, true);
    for (String more : new String[]{"", STRING, CHARSET}) stream(t, scanner, more, false);

    String prefs = "Ljava/util/prefs/Preferences;", type = "(Ljava/lang/Class;)" + prefs;
    t.on(prefs, "userRoot()" + prefs, (vm, self, a) -> of(vm).user);
    t.on(prefs, "systemRoot()" + prefs, (vm, self, a) -> of(vm).system);
    t.on(prefs, "userNodeForPackage" + type, (vm, self, a) -> node(vm, of(vm).user, a[0]));
    t.on(prefs, "systemNodeForPackage" + type, (vm, self, a) -> node(vm, of(vm).system, a[0]));

    String bundle = "Ljava/util/ResourceBundle;";
    t.on(bundle, "getBundle(" + STRING + ")" + bundle, (vm, self, a) -> bundle(vm, (String) a[0], vm.system.locale()));
    for (String more : new String[]{LOCALE, LOCALE + "Ljava/lang/ClassLoader;"})
      t.on(bundle, "getBundle(" + STRING + more + ")" + bundle, (vm, self, a) -> bundle(vm, (String) a[0], (Locale) vm.bridge.toHost(a[1], Locale.class)));
    t.on(bundle, "getBundle(" + STRING + CONTROL + ")" + bundle, (vm, self, a) -> bundle(vm, (String) a[0], vm.system.locale(), vm.loaders.app(), a[1]));
    t.on(bundle, "getBundle(" + STRING + LOCALE + CONTROL + ")" + bundle, (vm, self, a) -> bundle(vm, (String) a[0], a[1], vm.loaders.app(), a[2]));
    t.on(bundle, "getBundle(" + STRING + LOCALE + "Ljava/lang/ClassLoader;" + CONTROL + ")" + bundle, (vm, self, a) -> bundle(vm, (String) a[0], a[1], a[2], a[3]));
    t.on(bundle, "clearCache()V", (vm, self, a) -> null); // there is no cache
    t.on(bundle, "clearCache(Ljava/lang/ClassLoader;)V", (vm, self, a) -> null);
    t.on(CONTROL, "newBundle(" + STRING + LOCALE + STRING + "Ljava/lang/ClassLoader;Z)" + bundle, (vm, self, a) -> newBundle(vm, self, a[0], a[1], (String) a[2]));
    // The app's language, not the computer's.
    t.on(CONTROL, "getFallbackLocale(" + STRING + LOCALE + ")" + LOCALE, (vm, self, a) -> vm.system.locale().equals(vm.bridge.toHost(a[1], Locale.class)) ? null : vm.system.locale());

    // Android's parsers do not fetch what a document refers to.
    String dom = "Ljavax/xml/parsers/DocumentBuilderFactory;", sax = "Ljavax/xml/parsers/SAXParserFactory;", transform = "Ljavax/xml/transform/TransformerFactory;";
    factory(t, dom, GuestDocuments::domFactory, FactoryConfigurationError::new);
    factory(t, sax, GuestDocuments::saxFactory, FactoryConfigurationError::new);
    for (String owner : new String[]{dom, sax}) {
      Make<?> own = owner.equals(dom) ? GuestDocuments::domFactory : GuestDocuments::saxFactory;
      Core.Op aware = Core.library(HostApi.type(owner), owner, "setNamespaceAware", "(Z)V");
      for (String name : new String[]{"newNSInstance", "newDefaultNSInstance"}) t.on(owner, name + "()" + owner, (vm, self, a) -> {
        Object f = own.make();
        aware.call(vm, f, new Object[]{1});
        return f;
      });
      // Android's parsers include nothing.
      t.on(owner, "setXIncludeAware(Z)V", (vm, self, a) -> { throw new Vm.Thrown(new UnsupportedOperationException("This parser does not support specification \"Unknown\" version \"0.0\"")); });
    }
    // Android's knows no attribute. The JDK's can name a schema to fetch.
    t.on(dom, "setAttribute(" + STRING + "Ljava/lang/Object;)V", (vm, self, a) -> { throw new IllegalArgumentException((String) a[0]); });
    factory(t, transform, GuestDocuments::transformerFactory, javax.xml.transform.TransformerFactoryConfigurationError::new);
    // Android has the classes of javax.xml.validation and nothing that implements them, unless the app brings Xerces.
    String schema = "Ljavax/xml/validation/SchemaFactory;", xerces = "Lorg/apache/xerces/jaxp/validation/XMLSchemaFactory;";
    t.on(schema, "newInstance(" + STRING + ")" + schema, (vm, self, a) -> {
      if (Objects.requireNonNull(a[0]).equals(XMLConstants.W3C_XML_SCHEMA_NS_URI) && vm.definition(xerces) != null) return vm.construct(xerces);
      throw new IllegalArgumentException((String) a[0]);
    });
    t.on(schema, "newDefaultInstance()" + schema, (vm, self, a) -> { throw new Vm.Thrown(new UnsupportedOperationException("SchemaFactory")); });
    t.on(schema, "newInstance(" + STRING + STRING + "Ljava/lang/ClassLoader;)" + schema, (vm, self, a) -> {
      String name = a[1] == null ? null : "L" + ((String) a[1]).replace('.', '/') + ";";
      if (a[0] == null) throw new NullPointerException();
      if (name == null || vm.definition(name) == null) throw new IllegalArgumentException((String) a[0]);
      return vm.construct(name);
    });
    t.on("Lorg/xml/sax/helpers/XMLReaderFactory;", "createXMLReader()Lorg/xml/sax/XMLReader;", (vm, self, a) -> {
      SAXParserFactory f = saxFactory();
      f.setNamespaceAware(true);
      return f.newSAXParser().getXMLReader();
    });
    String builder = "Ljavax/xml/parsers/DocumentBuilder;", document = ")Lorg/w3c/dom/Document;", parser = "Ljavax/xml/parsers/SAXParser;";
    t.on(builder, "parse(" + FILE + document, (vm, self, a) -> ((DocumentBuilder) vm.bridge.toHost(self, DocumentBuilder.class)).parse(vm.storage.open(path(vm, a[0]))));
    t.on(builder, "parse(" + STRING + document, (vm, self, a) -> ((DocumentBuilder) vm.bridge.toHost(self, DocumentBuilder.class)).parse(GuestNet.url(vm, null, (String) a[0]).openStream()));
    for (String handler : new String[]{"Lorg/xml/sax/helpers/DefaultHandler;", "Lorg/xml/sax/HandlerBase;"}) {
      Class<?> c = HostApi.type(handler);
      for (String from : new String[]{FILE, STRING}) {
        Core.Op library = Core.library(SAXParser.class, parser, "parse", "(" + IN + handler + ")V");
        t.on(parser, "parse(" + from + handler + ")V", (vm, self, a) -> library.call(vm, self, new Object[]{
            a[0] instanceof String uri ? GuestNet.url(vm, null, uri).openStream() : vm.storage.open(path(vm, a[0])), a[1]}));
      }
    }
    // A node returned by a transformer, XPath or a child of a document can lead back to
    // the same Android document. Leave an app's own DOM and an explicitly chosen provider alone.
    String node = "Lorg/w3c/dom/Node;", domResult = "Ljavax/xml/transform/dom/DOMResult;";
    for (String method : new String[]{"getParentNode", "getOwnerDocument"}) {
      String desc = method.equals("getParentNode") ? "()" + node : "(" + document;
      Core.Op original = Core.library(Node.class, node, method, desc);
      t.on(node, method + desc, (vm, self, a) -> {
        Object result = original.call(vm, self, a);
        return result instanceof Node n ? DocumentImpl.guest(n) : result;
      });
    }
    Core.Op compare = Core.library(Node.class, node, "compareDocumentPosition", "(" + node + ")S");
    t.on(node, "compareDocumentPosition(" + node + ")S", (vm, self, a) -> {
      if (androidNode(self)) throw new Vm.Thrown(new UnsupportedOperationException("compareDocumentPosition"));
      return compare.call(vm, self, a);
    });
    // DOMResult checks that the next sibling belongs to its target via compareDocumentPosition.
    for (String tail : new String[]{"", STRING}) {
      String desc = "(" + node + node + tail + ")V";
      Core.Op init = Core.library(DOMResult.class, domResult, "<init>", desc);
      t.on(domResult, "<init>" + desc, (vm, self, a) -> {
        if (a[1] != null && androidNode(a[0])) throw new Vm.Thrown(new UnsupportedOperationException("compareDocumentPosition"));
        return init.call(vm, self, a);
      });
    }
    Core.Op next = Core.library(DOMResult.class, domResult, "setNextSibling", "(" + node + ")V");
    t.on(domResult, "setNextSibling(" + node + ")V", (vm, self, a) -> {
      DOMResult target = (DOMResult) vm.bridge.toHost(self, DOMResult.class);
      if (a[0] != null && androidNode(target.getNode())) throw new Vm.Thrown(new UnsupportedOperationException("compareDocumentPosition"));
      return next.call(vm, self, a);
    });
    // A document that has only an address is opened as the app would, not as this process can.
    String input = "Lorg/xml/sax/InputSource;", reader = "Lorg/xml/sax/XMLReader;", expression = "Ljavax/xml/xpath/XPathExpression;", xpath = "Ljavax/xml/xpath/XPath;";
    t.on(builder, "parse(" + input + document, (vm, self, a) -> ((DocumentBuilder) vm.bridge.toHost(self, DocumentBuilder.class)).parse(opened(vm, a[0])));
    for (String handler : new String[]{"Lorg/xml/sax/helpers/DefaultHandler;", "Lorg/xml/sax/HandlerBase;"}) {
      Core.Op library = Core.library(SAXParser.class, parser, "parse", "(" + input + handler + ")V");
      t.on(parser, "parse(" + input + handler + ")V", (vm, self, a) -> library.call(vm, self, new Object[]{opened(vm, a[0]), a[1]}));
    }
    // The property takes Object, so the ordinary bridge does not know to pass a guest
    // handler's LexicalHandler peer. The parser invokes it from Java during the parse.
    for (String owner : new String[]{reader, parser, "Lorg/apache/harmony/xml/ExpatReader;"}) {
      Core.Op property = Core.library(HostApi.type(owner), owner, "setProperty", "(" + STRING + "Ljava/lang/Object;)V");
      t.on(owner, "setProperty(" + STRING + "Ljava/lang/Object;)V", (vm, self, a) -> {
        if ("http://xml.org/sax/properties/lexical-handler".equals(a[0]) && a[1] instanceof Obj o
            && vm.isInstance(o, "Lorg/xml/sax/ext/LexicalHandler;"))
          return property.call(vm, self, new Object[]{a[0], vm.bridge.toHost(o, org.xml.sax.ext.LexicalHandler.class)});
        return property.call(vm, self, a);
      });
    }
    Core.Op readDocument = Core.library(org.xml.sax.XMLReader.class, reader, "parse", "(" + input + ")V");
    for (String owner : new String[]{reader, "Lorg/apache/harmony/xml/ExpatReader;"}) {
      t.on(owner, "parse(" + input + ")V", (vm, self, a) -> readDocument.call(vm, self, new Object[]{opened(vm, self, a[0])}));
      t.on(owner, "parse(" + STRING + ")V", (vm, self, a) -> readDocument.call(vm, self, new Object[]{opened(vm, self, new org.xml.sax.InputSource((String) a[0]))}));
    }
    // A filter and the old kind of parser take an address too. An app's class may answer either call.
    for (String owner : new String[]{"Lorg/xml/sax/helpers/XMLFilterImpl;", "Lorg/xml/sax/helpers/ParserAdapter;", "Lorg/xml/sax/helpers/XMLReaderAdapter;", "Lorg/xml/sax/Parser;"}) {
      Core.Op library = Core.library(HostApi.type(owner), owner, "parse", "(" + input + ")V");
      t.on(owner, "parse(" + input + ")V", (vm, self, a) -> library.call(vm, self, new Object[]{opened(vm, self, a[0])}));
      t.on(owner, "parse(" + STRING + ")V", (vm, self, a) -> vm.call(self, "parse", "(" + input + ")V", new org.xml.sax.InputSource((String) a[0])));
    }
    // So do a stylesheet and what it is run over.
    String from = "Ljavax/xml/transform/Source;", to = "Ljavax/xml/transform/Result;", handlers = "Ljavax/xml/transform/sax/SAXTransformerFactory;",
        run = "Ljavax/xml/transform/Transformer;", handler = "Ljavax/xml/transform/sax/TransformerHandler;", resolver = "Ljavax/xml/transform/URIResolver;";
    for (String[] call : new String[][]{{transform, "newTransformer", "", run}, {transform, "newTemplates", "", "Ljavax/xml/transform/Templates;"},
        {transform, "getAssociatedStylesheet", STRING + STRING + STRING, from}, {handlers, "newTransformerHandler", "", handler}, {handlers, "newXMLFilter", "", "Lorg/xml/sax/XMLFilter;"}}) {
      String desc = "(" + from + call[2] + ")" + call[3];
      Core.Op library = Core.library(HostApi.type(call[0]), call[0], call[1], desc);
      Core.Op op = (vm, self, a) -> {
        Object[] args = a.clone();
        try { args[0] = source(vm, a[0]); }
        catch (IOException | org.xml.sax.SAXException | ParserConfigurationException e) { throw new javax.xml.transform.TransformerConfigurationException(e); }
        return library.call(vm, self, args);
      };
      t.on(call[0], call[1] + desc, op);
      if (call[0].equals(transform)) t.on(handlers, call[1] + desc, op);
    }
    Core.Op runs = Core.library(HostApi.type(run), run, "transform", "(" + from + to + ")V");
    t.on(run, "transform(" + from + to + ")V", (vm, self, a) -> {
      try {
        Object in = source(vm, a[0]), out = result(vm, a[1]);
        try { return runs.call(vm, self, new Object[]{in, out}); }
        finally { if (out != a[1]) ((StreamResult) out).getOutputStream().close(); }
      } catch (IOException | org.xml.sax.SAXException | ParserConfigurationException e) { throw new javax.xml.transform.TransformerException(e); }
    });
    Core.Op ends = Core.library(HostApi.type(handler), handler, "setResult", "(" + to + ")V");
    t.on(handler, "setResult(" + to + ")V", (vm, self, a) -> {
      try { return ends.call(vm, self, new Object[]{result(vm, a[0])}); }
      catch (IOException e) { throw new IllegalArgumentException(e); }
    });
    // What an app's resolver answers may have only an address too.
    for (String owner : new String[]{transform, handlers, run}) {
      Class<?> c = HostApi.type(owner);
      Core.Op set = Core.library(c, owner, "setURIResolver", "(" + resolver + ")V"), get = Core.library(c, owner, "getURIResolver", "()" + resolver);
      t.on(owner, "setURIResolver(" + resolver + ")V", (vm, self, a) -> set.call(vm, self, new Object[]{a[0] == null ? null : new Resolver(vm, a[0])}));
      t.on(owner, "getURIResolver()" + resolver, (vm, self, a) -> get.call(vm, self, a) instanceof Resolver r ? r.given : null);
    }
    // XPath makes a parser of its own for a source, and that one fetches what the document refers to.
    t.on(xpath, "evaluate(" + STRING + input + ")" + STRING, (vm, self, a) -> ((XPath) vm.bridge.toHost(self, XPath.class)).evaluate((String) a[0], read(vm, a[1])));
    t.on(xpath, "evaluate(" + STRING + input + "Ljavax/xml/namespace/QName;)Ljava/lang/Object;", (vm, self, a) ->
        ((XPath) vm.bridge.toHost(self, XPath.class)).evaluate((String) a[0], read(vm, a[1]), (javax.xml.namespace.QName) vm.bridge.toHost(a[2], javax.xml.namespace.QName.class)));
    t.on(expression, "evaluate(" + input + ")" + STRING, (vm, self, a) -> ((XPathExpression) vm.bridge.toHost(self, XPathExpression.class)).evaluate(read(vm, a[0])));
    t.on(expression, "evaluate(" + input + "Ljavax/xml/namespace/QName;)Ljava/lang/Object;", (vm, self, a) ->
        ((XPathExpression) vm.bridge.toHost(self, XPathExpression.class)).evaluate(read(vm, a[0]), (javax.xml.namespace.QName) vm.bridge.toHost(a[1], javax.xml.namespace.QName.class)));
    // A file becomes its address, which is opened when the document is read or written.
    for (String owner : new String[]{"Ljavax/xml/transform/stream/StreamSource;", "Ljavax/xml/transform/stream/StreamResult;"}) {
      Core.Op library = Core.library(HostApi.type(owner), owner, "<init>", "(" + STRING + ")V");
      t.on(owner, "<init>(" + FILE + ")V", (vm, self, a) -> library.call(vm, self, new Object[]{address(vm, a[0])}));
      t.on(owner, "setSystemId(" + FILE + ")V", (vm, self, a) -> vm.call(self, "setSystemId", "(" + STRING + ")V", address(vm, a[0])));
    }
    for (String args : new String[]{"", STRING, STRING + "Z", STRING + "II", STRING + "IIZ"})
      t.on("Ljava/util/logging/FileHandler;", "<init>(" + args + ")V", (vm, self, a) -> { throw new UnsupportedOperationException("java.util.logging.FileHandler"); });
  }

  private static boolean androidNode(Object value) {
    return value instanceof DocumentImpl || value instanceof Node node && node.getClass().getClassLoader() == null
        && DocumentImpl.guest(node.getOwnerDocument()) instanceof DocumentImpl;
  }

  private static final String[] EXTERNAL = {"http://xml.org/sax/features/external-general-entities",
      "http://xml.org/sax/features/external-parameter-entities", "http://apache.org/xml/features/nonvalidating/load-external-dtd"};
  private static org.xml.sax.InputSource opened(Vm vm, Object given) throws IOException {
    var in = (org.xml.sax.InputSource) vm.bridge.toHost(given, org.xml.sax.InputSource.class);
    if (in == null || in.getCharacterStream() != null || in.getByteStream() != null || in.getSystemId() == null) return in;
    var out = new org.xml.sax.InputSource(GuestNet.url(vm, null, in.getSystemId()).openStream());
    out.setSystemId(in.getSystemId());
    out.setPublicId(in.getPublicId());
    out.setEncoding(in.getEncoding());
    return out;
  }

  /** A document for XPath, which keeps namespaces. */
  private static org.w3c.dom.Document read(Vm vm, Object given) throws javax.xml.xpath.XPathExpressionException {
    try {
      DocumentBuilderFactory f = domFactory();
      f.setNamespaceAware(true);
      return f.newDocumentBuilder().parse(opened(vm, java.util.Objects.requireNonNull(given)));
    } catch (NullPointerException | Vm.Thrown e) { throw e; }
    catch (Exception e) { throw new javax.xml.xpath.XPathExpressionException(e); }
  }

  private static org.xml.sax.InputSource opened(Vm vm, Object self, Object given) throws IOException {
    var in = (org.xml.sax.InputSource) vm.bridge.toHost(given, org.xml.sax.InputSource.class);
    return in != null && (self instanceof Obj o ? vm.bridge.peer(o) : self) instanceof org.xml.sax.XMLFilter filter ? opened(vm, filter, in) : opened(vm, in);
  }

  /** For a reader: one the app wrote gets the address as it is. One it derived from a filter may answer an address itself, so
   * where nothing is there it hears of that only by reading. Without a stream the JDK's reader would open the Mac's own file. */
  private static org.xml.sax.InputSource opened(Vm vm, org.xml.sax.XMLReader reader, org.xml.sax.InputSource in) throws IOException {
    boolean app = false;
    for (; reader instanceof org.xml.sax.XMLFilter f; reader = f.getParent()) app |= reader instanceof HostPeer;
    if (reader instanceof HostPeer) return in;
    try { return opened(vm, in); }
    catch (IOException e) {
      if (!app) throw e;
      var none = new org.xml.sax.InputSource(new InputStream() {
        @Override public int read() throws IOException { throw e; }
      });
      none.setSystemId(in.getSystemId());
      none.setPublicId(in.getPublicId());
      return none;
    }
  }

  /** A stylesheet or a document to transform, read by a parser that fetches nothing. */
  private static Object source(Vm vm, Object given) throws IOException, org.xml.sax.SAXException, ParserConfigurationException {
    Object source = vm.bridge.toHost(given, javax.xml.transform.Source.class);
    org.xml.sax.InputSource in;
    org.xml.sax.XMLReader reader = null;
    if (source instanceof SAXSource s) {
      in = s.getInputSource();
      reader = s.getXMLReader();
    } else if (source instanceof StreamSource s) {
      if (s.getInputStream() == null && s.getReader() == null && s.getSystemId() == null) return given; // an empty document
      in = new org.xml.sax.InputSource(s.getSystemId());
      in.setPublicId(s.getPublicId());
      in.setByteStream(s.getInputStream());
      in.setCharacterStream(s.getReader());
    } else return given;
    if (in == null) return given;
    if (reader == null) {
      // Xalan asks for both namespaces and prefixes when copying a stream. Only an
      // explicit Android SAXSource is subject to ExpatReader's restriction on that pair.
      SAXParserFactory f = SAXParserFactory.newDefaultNSInstance();
      for (String feature : EXTERNAL) f.setFeature(feature, false);
      reader = f.newSAXParser().getXMLReader();
    }
    org.xml.sax.InputSource open = opened(vm, reader, in);
    return open == in && source instanceof SAXSource s && s.getXMLReader() != null ? given : new SAXSource(reader, open);
  }

  private record Resolver(Vm vm, Object given) implements javax.xml.transform.URIResolver {
    @Override public javax.xml.transform.Source resolve(String href, String base) throws javax.xml.transform.TransformerException {
      var app = (javax.xml.transform.URIResolver) vm.bridge.toHost(given, javax.xml.transform.URIResolver.class);
      try { return (javax.xml.transform.Source) source(vm, app.resolve(href, base)); }
      catch (IOException | org.xml.sax.SAXException | ParserConfigurationException e) { throw new javax.xml.transform.TransformerException(e); }
    }
  }

  /** A result that has only an address, as the app's file there. */
  private static Object result(Vm vm, Object given) throws IOException {
    Object target = vm.bridge.toHost(given, javax.xml.transform.Result.class);
    if (target instanceof DOMResult dom && dom.getNode() == null) {
      try { dom.setNode(domFactory().newDocumentBuilder().newDocument()); }
      catch (ParserConfigurationException e) { throw new IOException(e); }
    }
    if (!(target instanceof StreamResult r)
        || r.getOutputStream() != null || r.getWriter() != null || r.getSystemId() == null) return given;
    String address = r.getSystemId(), path = address;
    if (address.matches("[A-Za-z][A-Za-z0-9+.-]*:.*")) {
      try {
        var uri = new java.net.URI(address);
        path = uri.getScheme().equalsIgnoreCase("file") ? uri.getPath() : null;
      } catch (java.net.URISyntaxException e) { throw new IOException(e); }
      if (path == null) throw new IOException("cannot write to " + address);
    }
    StreamResult out = new StreamResult(vm.storage.create(path));
    out.setSystemId(address);
    return out;
  }

  private static String address(Vm vm, Object file) {
    try { return new java.net.URI("file", null, path(vm, file).startsWith("/") ? path(vm, file) : "/" + path(vm, file), null).toASCIIString(); }
    catch (java.net.URISyntaxException e) { throw new IllegalArgumentException(e); }
  }

  private interface Make<T> { T make() throws Exception; }

  /** The ways to ask for a factory: Android's own, which read no address that a document names, or a class of the app. */
  private static void factory(HostHooks.Table t, String owner, Make<?> own, java.util.function.Function<String, Error> missing) {
    t.on(owner, "newInstance()" + owner, (vm, self, a) -> own.make());
    t.on(owner, "newDefaultInstance()" + owner, (vm, self, a) -> own.make());
    t.on(owner, "newInstance(" + STRING + "Ljava/lang/ClassLoader;)" + owner, (vm, self, a) -> {
      if (a[0] == null) throw missing.apply("factoryClassName == null");
      String name = (String) a[0], type = "L" + name.replace('.', '/') + ";";
      if (vm.definition(type) != null) return vm.construct(type);
      // A caller explicitly choosing the JDK's built-in DOM gets its ordinary nodes, still
      // parsed with the same external access restrictions. Do not load an arbitrary provider.
      if (owner.equals("Ljavax/xml/parsers/DocumentBuilderFactory;") && name.equals(DocumentBuilderFactory.newDefaultInstance().getClass().getName()))
        return new DocumentBuilderFactoryImpl(false);
      if (name.startsWith("org.apache.harmony.xml.parsers.") || name.startsWith("org.apache.xalan.processor.")) return own.make();
      throw missing.apply("Provider " + name + " not found");
    });
  }

  private static DocumentBuilderFactory domFactory() {
    return new DocumentBuilderFactoryImpl();
  }

  // A stylesheet can call Java by name on some JDKs: that would be this process, not the app.
  private static TransformerFactory transformerFactory() throws Exception {
    TransformerFactory f = TransformerFactory.newInstance();
    f.setFeature(XMLConstants.FEATURE_SECURE_PROCESSING, true);
    f.setAttribute(XMLConstants.ACCESS_EXTERNAL_DTD, "");
    f.setAttribute(XMLConstants.ACCESS_EXTERNAL_STYLESHEET, "");
    return f;
  }

  private static SAXParserFactory saxFactory() {
    return new SAXParserFactoryImpl();
  }
}
