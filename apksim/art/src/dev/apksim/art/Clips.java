package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;

/** ClipData, its items and description, and this guest's own clipboard. The host clipboard is never read. */
final class Clips {
  static final String CLIP = "Landroid/content/ClipData;", ITEM = "Landroid/content/ClipData$Item;";
  static final String ABOUT = "Landroid/content/ClipDescription;", MANAGER = "Landroid/content/ClipboardManager;";
  private static final String S = "Ljava/lang/String;", C = "Ljava/lang/CharSequence;", CONTEXT = "Landroid/content/Context;";
  private static final String LISTENER = "Landroid/content/ClipboardManager$OnPrimaryClipChangedListener;";

  record Clip(Obj description, List<Obj> items) {}
  record Item(Object text, String html, Obj intent, Obj uri) {}
  static final class About {
    final Object label;
    final List<String> types;
    final long created;
    Obj extras;
    About(Object label, List<String> types) { this(label, types, System.currentTimeMillis()); }
    About(Object label, List<String> types, long created) {
      this.label = label;
      this.types = types;
      this.created = created;
    }
  }
  private static final class Board {
    Obj clip;
    final List<Object> listeners = new ArrayList<>();
  }

  private Clips() {}

  private static Obj entry(Object text, String html, Obj intent, Obj uri) {
    Obj out = new Obj(ITEM);
    out.data = new Item(text, html, intent, uri);
    return out;
  }

  private static Obj clip(Object label, List<String> types, Obj item) {
    Obj about = new Obj(ABOUT), out = new Obj(CLIP);
    about.data = new About(label, new ArrayList<>(types));
    out.data = new Clip(about, new ArrayList<>(List.of(item)));
    return out;
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    return switch (owner) {
      case CLIP -> clip(vm, method, self, a);
      case ITEM -> item(vm, method, self, a);
      case ABOUT -> about(vm, method, self, a);
      default -> board(vm, method, a);
    };
  }

  private static Object clip(Vm vm, String method, Obj self, Object[] a) {
    switch (method) {
      case "newPlainText(" + C + C + ")" + CLIP -> { return clip(a[0], List.of("text/plain"), entry(a[1], null, null, null)); }
      case "newHtmlText(" + C + C + S + ")" + CLIP -> { return clip(a[0], List.of("text/html"), entry(a[1], (String) a[2], null, null)); }
      case "newIntent(" + C + Intents.TYPE + ")" + CLIP -> { return clip(a[0], List.of("text/vnd.android.intent"), entry(null, null, (Obj) a[1], null)); }
      case "newRawUri(" + C + GuestUri.TYPE + ")" + CLIP -> { return clip(a[0], List.of("text/uri-list"), entry(null, null, null, (Obj) a[1])); }
      case "newUri(Landroid/content/ContentResolver;" + C + GuestUri.TYPE + ")" + CLIP -> {
        String type = "content".equals(GuestUri.of(a[2]).scheme()) ? Providers.type(vm, GuestUri.of(a[2])) : null;
        return clip(a[1], type == null ? List.of("text/uri-list") : List.of(type, "text/uri-list"), entry(null, null, null, (Obj) a[2]));
      }
      case "<init>(" + C + "[" + S + ITEM + ")V" -> {
        self.data = clip(a[0], List.of((String[]) a[1]), (Obj) a[2]).data;
        return null;
      }
      case "<init>(" + ABOUT + ITEM + ")V" -> { self.data = new Clip((Obj) a[0], new ArrayList<>(List.of((Obj) a[1]))); return null; }
      case "<init>(" + CLIP + ")V" -> { Clip from = (Clip) ((Obj) a[0]).data; self.data = new Clip(from.description, new ArrayList<>(from.items)); return null; }
    }
    if (self == null || !(self.data instanceof Clip c)) return Platform.MISSING;
    return switch (method) {
      case "getItemCount()I" -> c.items.size();
      case "getItemAt(I)" + ITEM -> {
        if ((int) a[0] < 0 || (int) a[0] >= c.items.size()) throw new Vm.Thrown(new IndexOutOfBoundsException((int) a[0]));
        yield c.items.get((int) a[0]);
      }
      case "getDescription()" + ABOUT -> c.description;
      case "addItem(" + ITEM + ")V" -> { c.items.add((Obj) Objects.requireNonNull(a[0])); yield null; }
      case "addItem(Landroid/content/ContentResolver;" + ITEM + ")V" -> {
        c.items.add((Obj) Objects.requireNonNull(a[1]));
        Item item = (Item) ((Obj) a[1]).data;
        List<String> types = ((About) c.description.data).types;
        String type = item.html != null ? "text/html" : item.text != null ? "text/plain" : item.intent != null ? "text/vnd.android.intent"
            : item.uri != null ? Objects.requireNonNullElse(Providers.type(vm, GuestUri.of(item.uri)), "text/uri-list") : null;
        if (type != null && !types.contains(type)) types.add(type);
        yield null;
      }
      case "describeContents()I" -> 0;
      case "toString()" + S -> text(vm, c);
      default -> Platform.MISSING;
    };
  }

  private static int length(Vm vm, Object text) { return (int) vm.call(text, "length", "()I"); }
  /** What a clip holds, by kind and length, never the text itself. */
  private static String text(Vm vm, Clip clip) {
    About about = (About) clip.description.data;
    StringBuilder out = new StringBuilder("ClipData { ").append(String.join(" ", about.types));
    if (about.label != null) out.append(" hasLabel(").append(length(vm, about.label)).append(')');
    if (clip.items.size() != 1) out.append(' ').append(clip.items.size()).append(" items:");
    for (Obj o : clip.items) {
      Item i = (Item) o.data;
      List<String> parts = new ArrayList<>();
      if (i.html != null) parts.add("H(" + i.html.length() + ")");
      if (i.text != null) parts.add("T(" + length(vm, i.text) + ")");
      if (i.uri != null) parts.add("U(" + GuestUri.of(i.uri).scheme() + ")");
      if (i.intent != null) parts.add("I(" + ((Intents) i.intent.data).action + ")");
      out.append(" {").append(parts.isEmpty() ? "NULL" : String.join(" ", parts)).append('}');
    }
    return out.append(" }").toString();
  }

  private static Object item(Vm vm, String method, Obj self, Object[] a) {
    if (method.startsWith("<init>(")) {
      Object text = null;
      String html = null;
      Obj intent = null, uri = null;
      switch (method) {
        case "<init>(" + C + ")V" -> text = a[0];
        case "<init>(" + C + S + ")V" -> { text = a[0]; html = (String) a[1]; }
        case "<init>(" + Intents.TYPE + ")V" -> intent = (Obj) a[0];
        case "<init>(" + GuestUri.TYPE + ")V" -> uri = (Obj) a[0];
        case "<init>(" + C + Intents.TYPE + GuestUri.TYPE + ")V" -> { text = a[0]; intent = (Obj) a[1]; uri = (Obj) a[2]; }
        case "<init>(" + C + S + Intents.TYPE + GuestUri.TYPE + ")V" -> { text = a[0]; html = (String) a[1]; intent = (Obj) a[2]; uri = (Obj) a[3]; }
        default -> { return Platform.MISSING; }
      }
      self.data = new Item(text, html, intent, uri);
      return null;
    }
    if (self == null || !(self.data instanceof Item item)) return Platform.MISSING;
    return switch (method) {
      case "getText()" + C -> item.text;
      case "getHtmlText()" + S -> item.html;
      case "getIntent()" + Intents.TYPE -> item.intent;
      case "getUri()" + GuestUri.TYPE -> item.uri;
      case "coerceToText(" + CONTEXT + ")" + C, "coerceToStyledText(" + CONTEXT + ")" + C -> {
        if (item.text != null) yield item.text;
        if (item.uri != null) yield Providers.text(vm, item.uri);
        if (item.intent != null) yield vm.call(item.intent, "toUri", "(I)" + S, 1);
        yield "";
      }
      case "coerceToHtmlText(" + CONTEXT + ")" + S -> {
        if (item.html != null) yield item.html;
        String plain = String.valueOf(item(vm, "coerceToText(" + CONTEXT + ")" + C, self, a));
        yield plain.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;");
      }
      default -> Platform.MISSING;
    };
  }

  private static boolean matches(String type, String wanted) {
    return wanted.equals("*/*") || wanted.equals(type) || wanted.endsWith("/*") && type.startsWith(wanted.substring(0, wanted.length() - 1));
  }

  private static Object about(Vm vm, String method, Obj self, Object[] a) {
    switch (method) {
      case "compareMimeTypes(" + S + S + ")Z" -> { return matches((String) a[0], (String) a[1]) ? 1 : 0; }
      case "<init>(" + C + "[" + S + ")V" -> { self.data = new About(a[0], new ArrayList<>(List.of((String[]) a[1]))); return null; }
      case "<init>(" + ABOUT + ")V" -> { About from = (About) ((Obj) a[0]).data; self.data = new About(from.label, new ArrayList<>(from.types)); return null; }
    }
    if (self == null || !(self.data instanceof About about)) return Platform.MISSING;
    return switch (method) {
      case "getLabel()" + C -> about.label;
      case "getMimeTypeCount()I" -> about.types.size();
      case "getMimeType(I)" + S -> about.types.get((int) a[0]);
      case "hasMimeType(" + S + ")Z" -> about.types.stream().anyMatch(t -> matches(t, (String) a[0])) ? 1 : 0;
      case "filterMimeTypes(" + S + ")[" + S -> {
        String[] found = about.types.stream().filter(t -> matches(t, (String) a[0])).toArray(String[]::new);
        yield found.length == 0 ? null : found;
      }
      case "getTimestamp()J" -> about.created;
      case "getExtras()Landroid/os/PersistableBundle;" -> about.extras;
      case "setExtras(Landroid/os/PersistableBundle;)V" -> { about.extras = (Obj) a[0]; yield null; }
      case "isStyledText()Z" -> 0;
      case "getClassificationStatus()I" -> 1; // CLASSIFICATION_NOT_COMPLETE, no text classifier runs here
      case "describeContents()I" -> 0;
      default -> Platform.MISSING;
    };
  }

  private static Object board(Vm vm, String method, Object[] a) {
    Board board = vm.state(Board.class, v -> new Board());
    Obj clip = method.startsWith("get") || method.startsWith("has") ? current(vm) : null;
    switch (method) {
      case "setPrimaryClip(" + CLIP + ")V" -> set(vm, (Obj) Objects.requireNonNull(a[0], "clip"));
      case "clearPrimaryClip()V" -> set(vm, null);
      case "getPrimaryClip()" + CLIP -> { return clip; }
      case "getPrimaryClipDescription()" + ABOUT -> { return clip == null ? null : ((Clip) clip.data).description; }
      case "hasPrimaryClip()Z" -> { return clip == null ? 0 : 1; }
      case "getText()" + C -> { return clip == null ? null : vm.call(((Clip) clip.data).items.get(0), "coerceToText", "(" + CONTEXT + ")" + C, vm.framework.app); }
      case "hasText()Z" -> { return clip != null && ((Item) ((Clip) clip.data).items.get(0).data).text != null ? 1 : 0; }
      case "setText(" + C + ")V" -> set(vm, a[0] == null ? null : clip(null, List.of("text/plain"), entry(a[0], null, null, null)));
      case "addPrimaryClipChangedListener(" + LISTENER + ")V" -> { synchronized (board) { board.listeners.add(a[0]); } }
      case "removePrimaryClipChangedListener(" + LISTENER + ")V" -> { synchronized (board) { board.listeners.removeIf(l -> l == a[0]); } }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  /** The device has one clipboard: with several processes of the app, the default one holds it. */
  static Obj current(Vm vm) {
    if (vm.processes != null && vm.processes.isOther()) return vm.processes.clip();
    Board board = vm.state(Board.class, v -> new Board());
    synchronized (board) { return board.clip; }
  }

  static void set(Vm vm, Obj clip) {
    if (vm.processes != null && vm.processes.isOther()) { vm.processes.setClip(clip); return; }
    Board board = vm.state(Board.class, v -> new Board());
    synchronized (board) { board.clip = clip; }
    changed(vm);
    if (vm.processes != null) vm.processes.clipChanged();
  }

  /** Tells this process's listeners. */
  static void changed(Vm vm) {
    Board board = vm.state(Board.class, v -> new Board());
    List<Object> told;
    synchronized (board) { told = List.copyOf(board.listeners); }
    for (Object listener : told) vm.framework.loopers.postMain(() -> vm.call(listener, "onPrimaryClipChanged", "()V"));
  }
}
