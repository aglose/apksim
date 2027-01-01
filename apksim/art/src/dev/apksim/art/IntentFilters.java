package dev.apksim.art;

import dev.apksim.ArtFilter;
import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/** android.content.IntentFilter as the app builds and queries it. */
final class IntentFilters {
  static final String TYPE = "Landroid/content/IntentFilter;";
  private static final String S = "Ljava/lang/String;", PATTERN = "Landroid/os/PatternMatcher;", ITERATOR = "Ljava/util/Iterator;";
  private static final String AUTHORITY = "Landroid/content/IntentFilter$AuthorityEntry;";

  private IntentFilters() {}

  static ArtFilter of(Object peer) { return (ArtFilter) ((Obj) peer).data; }

  static ArtFilter copy(ArtFilter from) {
    ArtFilter to = new ArtFilter();
    to.actions.addAll(from.actions);
    to.categories.addAll(from.categories);
    to.schemes.addAll(from.schemes);
    to.types.addAll(from.types);
    to.authorities.addAll(from.authorities);
    to.paths.addAll(from.paths);
    to.parts.addAll(from.parts);
    to.priority = from.priority;
    to.autoVerify = from.autoVerify;
    return to;
  }

  private static void type(Vm vm, ArtFilter filter, String type) {
    int slash = type.indexOf('/');
    if (slash <= 0 || type.length() < slash + 2)
      throw Platform.error(vm, "Landroid/content/IntentFilter$MalformedMimeTypeException;", type);
    ArtFilter.add(filter.types, type);
  }

  private static int within(List<?> list, int index) {
    if (index < 0 || index >= list.size()) throw new Vm.Thrown(new IndexOutOfBoundsException(index));
    return index;
  }

  private static Obj authority(ArtFilter.Authority value) {
    Obj out = new Obj(AUTHORITY);
    out.data = value;
    return out;
  }

  private static Obj pattern(ArtFilter.Path path) {
    Obj out = new Obj(PATTERN);
    out.data = path;
    return out;
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (owner.equals(AUTHORITY)) return authority(method, self, a);
    if (owner.equals(PATTERN)) return pattern(method, self, a);
    if (self == null) {
      if (!method.equals("create(" + S + S + ")" + TYPE)) return Platform.MISSING;
      ArtFilter made = new ArtFilter();
      ArtFilter.add(made.actions, (String) a[0]);
      type(vm, made, (String) a[1]);
      Obj out = new Obj(TYPE);
      out.data = made;
      return out;
    }
    switch (method) {
      case "<init>()V" -> { self.data = new ArtFilter(); return null; }
      case "<init>(" + TYPE + ")V" -> { self.data = copy(of(a[0])); return null; }
      case "<init>(" + S + ")V", "<init>(" + S + S + ")V" -> {
        ArtFilter made = new ArtFilter();
        ArtFilter.add(made.actions, (String) a[0]);
        if (a.length > 1) type(vm, made, (String) a[1]);
        self.data = made;
        return null;
      }
    }
    if (!(self.data instanceof ArtFilter f)) return Platform.MISSING;
    switch (method) {
      case "addAction(" + S + ")V" -> ArtFilter.add(f.actions, (String) a[0]);
      case "addCategory(" + S + ")V" -> ArtFilter.add(f.categories, (String) a[0]);
      case "addDataScheme(" + S + ")V" -> ArtFilter.add(f.schemes, (String) a[0]);
      case "addDataType(" + S + ")V" -> type(vm, f, (String) a[0]);
      case "addDataAuthority(" + S + S + ")V" ->
          f.authorities.add(new ArtFilter.Authority((String) a[0], a[1] == null ? -1 : Integer.parseInt((String) a[1])));
      case "addDataPath(" + S + "I)V" -> f.paths.add(new ArtFilter.Path((String) a[0], (int) a[1]));
      case "addDataSchemeSpecificPart(" + S + "I)V" -> f.parts.add(new ArtFilter.Path((String) a[0], (int) a[1]));
      case "setPriority(I)V" -> f.priority = (int) a[0];
      case "getPriority()I" -> { return f.priority; }
      case "countActions()I" -> { return f.actions.size(); }
      case "getAction(I)" + S -> { return f.actions.get(within(f.actions, (int) a[0])); }
      case "hasAction(" + S + ")Z", "matchAction(" + S + ")Z" -> { return a[0] != null && f.actions.contains(a[0]) ? 1 : 0; }
      case "actionsIterator()" + ITERATOR -> { return f.actions.isEmpty() ? null : f.actions.iterator(); }
      case "countCategories()I" -> { return f.categories.size(); }
      case "getCategory(I)" + S -> { return f.categories.get(within(f.categories, (int) a[0])); }
      case "hasCategory(" + S + ")Z" -> { return a[0] != null && f.categories.contains(a[0]) ? 1 : 0; }
      case "categoriesIterator()" + ITERATOR -> { return f.categories.isEmpty() ? null : f.categories.iterator(); }
      case "matchCategories(Ljava/util/Set;)" + S -> {
        for (Object wanted : Beans.list(vm, a[0])) if (!f.categories.contains(wanted)) return wanted;
        return null;
      }
      case "countDataSchemes()I" -> { return f.schemes.size(); }
      case "getDataScheme(I)" + S -> { return f.schemes.get(within(f.schemes, (int) a[0])); }
      case "hasDataScheme(" + S + ")Z" -> { return f.schemes.contains(a[0]) ? 1 : 0; }
      case "schemesIterator()" + ITERATOR -> { return f.schemes.isEmpty() ? null : f.schemes.iterator(); }
      case "hasDataType(" + S + ")Z" -> { return f.type((String) a[0]) ? 1 : 0; }
      case "countDataTypes()I" -> { return f.types.size(); }
      case "getDataType(I)" + S -> { return f.types.get(within(f.types, (int) a[0])); }
      case "typesIterator()" + ITERATOR -> { return f.types.isEmpty() ? null : f.types.iterator(); }
      case "countDataAuthorities()I" -> { return f.authorities.size(); }
      case "getDataAuthority(I)" + AUTHORITY -> { return authority(f.authorities.get(within(f.authorities, (int) a[0]))); }
      case "authoritiesIterator()" + ITERATOR -> {
        return f.authorities.isEmpty() ? null : new ArrayList<>(f.authorities.stream().map(IntentFilters::authority).toList()).iterator();
      }
      case "countDataPaths()I" -> { return f.paths.size(); }
      case "getDataPath(I)" + PATTERN -> { return pattern(f.paths.get(within(f.paths, (int) a[0]))); }
      case "pathsIterator()" + ITERATOR -> {
        return f.paths.isEmpty() ? null : new ArrayList<>(f.paths.stream().map(IntentFilters::pattern).toList()).iterator();
      }
      case "matchData(" + S + S + GuestUri.TYPE + ")I" -> { return f.matchData((String) a[0], (String) a[1], Packages.address(GuestUri.of(a[2]))); }
      case "match(Landroid/content/ContentResolver;" + Intents.TYPE + "Z" + S + ")I" -> {
        Intents i = Intents.of(a[1]);
        return f.match(i.action, (int) a[2] != 0 ? i.resolveType(vm) : i.mimeType, i.data == null ? null : i.data.scheme(),
            Packages.address(i.data), i.categories);
      }
      case "match(" + S + S + S + GuestUri.TYPE + "Ljava/util/Set;" + S + ")I" -> {
        List<String> categories = new ArrayList<>();
        for (Object c : Beans.list(vm, a[4])) categories.add((String) c);
        return f.match((String) a[0], (String) a[1], (String) a[2], Packages.address(GuestUri.of(a[3])), categories);
      }
      case "describeContents()I" -> { return 0; }
      case "dump(Landroid/util/Printer;" + S + ")V" -> {
        for (String line : lines(f)) vm.call(a[0], "println", "(" + S + ")V", a[1] + line);
      }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  /** What an app logs about a filter: a line for each thing it asks for. */
  private static List<String> lines(ArtFilter f) {
    List<String> out = new ArrayList<>();
    for (String v : f.actions) out.add("Action: \"" + v + "\"");
    for (String v : f.categories) out.add("Category: \"" + v + "\"");
    for (String v : f.schemes) out.add("Scheme: \"" + v + "\"");
    for (ArtFilter.Path v : f.parts) out.add("Ssp: \"" + pattern("toString()" + S, pattern(v), new Object[0]) + "\"");
    for (ArtFilter.Authority v : f.authorities) {
      Obj entry = authority(v);
      out.add("Authority: \"" + v.host().replaceFirst("^\\*", "") + "\": " + authority("getPort()I", entry, new Object[0]) + (v.host().startsWith("*") ? " WILD" : ""));
    }
    for (ArtFilter.Path v : f.paths) out.add("Path: \"" + pattern("toString()" + S, pattern(v), new Object[0]) + "\"");
    for (String v : f.types) out.add("StaticType: \"" + (v.endsWith("/*") ? v.substring(0, v.length() - 2) : v) + "\"");
    boolean partial = f.types.stream().anyMatch(t -> t.endsWith("/*"));
    if (f.priority != 0 || partial) out.add("mPriority=" + f.priority + ", mOrder=0, mHasStaticPartialTypes=" + partial + ", mHasDynamicPartialTypes=false");
    if (f.autoVerify) out.add("AutoVerify=true");
    return out;
  }

  private static Object authority(String method, Obj self, Object[] a) {
    if (method.equals("<init>(" + S + S + ")V")) {
      self.data = new ArtFilter.Authority((String) a[0], a[1] == null ? -1 : Integer.parseInt((String) a[1]));
      return null;
    }
    if (self == null || !(self.data instanceof ArtFilter.Authority value)) return Platform.MISSING;
    return switch (method) {
      case "getHost()" + S -> value.host();
      case "getPort()I" -> value.port();
      case "match(" + GuestUri.TYPE + ")I" -> value.match(GuestUri.of(a[0]).host(), GuestUri.of(a[0]).port());
      default -> Platform.MISSING;
    };
  }

  private static Object pattern(String method, Obj self, Object[] a) {
    if (method.equals("<init>(" + S + "I)V")) {
      self.data = new ArtFilter.Path((String) a[0], (int) a[1]);
      return null;
    }
    if (self == null || !(self.data instanceof ArtFilter.Path value)) return Platform.MISSING;
    return switch (method) {
      case "getPath()" + S -> value.text();
      case "getType()I" -> value.kind();
      case "toString()" + S -> "PatternMatcher{" + switch (value.kind()) { case 0 -> "LITERAL"; case 1 -> "PREFIX"; case 2 -> "GLOB"; case 3 -> "AGLOB"; case 4 -> "SUFFIX"; default -> "?"; } + ": " + value.text() + "}";
      case "match(" + S + ")Z" -> value.matches((String) a[0]) ? 1 : 0;
      default -> Platform.MISSING;
    };
  }
}
