package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/** Back/forward history of one ART WebView, mirroring runtime's PageHistory. */
final class WebHistory {
  private static final int MOST = 50, VERSION = 1;

  record Text(byte[] data, String mime, String base, String history, boolean needsWeb) {}

  static final class Entry {
    String url;
    String original;
    String title = "";
    long item;
    Text text;
    long document;
    boolean moved;
    boolean failed;
    long form;
  }

  private final List<Entry> entries = new ArrayList<>();
  private int index = -1;
  private long last;

  Entry current() { return at(index); }

  Entry from(Entry from, int steps) {
    int i = entries.indexOf(from);
    long to = (long) (i < 0 ? index : i) + steps;
    return index < 0 || to < 0 || to >= entries.size() ? null : entries.get((int) to);
  }

  private Entry at(int i) { return i < 0 || i >= entries.size() ? null : entries.get(i); }

  Entry arrived(boolean app, Entry target, String asked, long item, boolean replaced) {
    Entry known = null, now = current();
    for (Entry e : entries) if (item != 0 && e.item == item) known = e;
    Entry at;
    if (app) {
      if (entries.contains(target) && (known == null || known == target || target.item == 0)) at = target;
      else if (target != null && known != null) at = known;
      else if (now != null && item != 0 && (known == now || now.item == 0 && now.text == null && now.url.equals(asked))) at = now;
      else at = push();
    } else if (known != null && now != null && now.item == 0 && item == last) {
      at = now;
    } else if (known != null) {
      at = known;
    } else {
      at = replaced && now != null ? now : push();
    }
    if (known != null && known != at) known.item = 0;
    at.item = item;
    if (item != 0) last = item;
    index = entries.indexOf(at);
    return at;
  }

  Entry failed(Entry target, String url) {
    Entry now = current();
    Entry at = entries.contains(target) ? target : now != null && now.text == null && now.url.equals(url) ? now : push();
    index = entries.indexOf(at);
    at.url = url;
    if (!at.failed) at.title = "";
    at.failed = true;
    at.text = null;
    at.moved = false;
    if (at.form != 0) at.item = 0;
    if (at.original == null) at.original = url;
    return at;
  }

  private Entry push() {
    entries.subList(index + 1, entries.size()).clear();
    if (entries.size() == MOST) entries.remove(0);
    Entry e = new Entry();
    entries.add(e);
    index = entries.size() - 1;
    return e;
  }

  void clear() {
    Entry now = current();
    entries.clear();
    if (now != null) entries.add(now);
    index = entries.size() - 1;
  }

  void forgetItems(boolean forms) {
    for (Entry e : entries) {
      e.item = 0;
      if (forms && e.form != 0) e.form = -1;
    }
    last = 0;
  }

  byte[] save() {
    if (index < 0) return null;
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    try (DataOutputStream out = new DataOutputStream(bytes)) {
      out.writeInt(VERSION);
      out.writeInt(index);
      out.writeInt(entries.size());
      for (Entry e : entries) {
        write(out, e.url == null ? "" : e.url);
        write(out, e.original == null ? "" : e.original);
        write(out, e.title == null ? "" : e.title);
        out.writeBoolean(e.form != 0 && !e.moved);
        out.writeBoolean(e.text != null);
        if (e.text == null) continue;
        write(out, e.text.data());
        write(out, e.text.mime());
        write(out, e.text.base());
        write(out, e.text.history());
        out.writeBoolean(e.text.needsWeb());
      }
    } catch (IOException e) {
      throw new AssertionError(e);
    }
    return bytes.toByteArray();
  }

  boolean restore(byte[] saved) {
    List<Entry> read = new ArrayList<>();
    int at;
    try (DataInputStream in = new DataInputStream(new ByteArrayInputStream(saved))) {
      if (in.readInt() != VERSION) return false;
      at = in.readInt();
      int n = in.readInt();
      if (at < 0 || at >= n || n > MOST) return false;
      for (int i = 0; i < n; i++) {
        Entry e = new Entry();
        e.url = text(in);
        e.original = text(in);
        e.title = text(in);
        e.form = in.readBoolean() ? -1 : 0;
        if (in.readBoolean()) e.text = new Text(bytes(in), text(in), text(in), text(in), in.readBoolean());
        read.add(e);
      }
    } catch (IOException e) {
      return false;
    }
    entries.clear();
    entries.addAll(read);
    index = at;
    last = 0;
    return true;
  }

  private static void write(DataOutputStream out, String s) throws IOException {
    write(out, s.getBytes(StandardCharsets.UTF_8));
  }

  private static void write(DataOutputStream out, byte[] b) throws IOException {
    out.writeInt(b.length);
    out.write(b);
  }

  private static byte[] bytes(DataInputStream in) throws IOException {
    int n = in.readInt();
    if (n < 0 || n > in.available()) throw new IOException("cut short");
    return in.readNBytes(n);
  }

  private static String text(DataInputStream in) throws IOException {
    return new String(bytes(in), StandardCharsets.UTF_8);
  }

  static String title(String title, String url) {
    if (title != null && !title.isEmpty()) return title;
    if (url == null) return "";
    if (url.regionMatches(true, 0, "file:", 0, 5)) {
      String path = url;
      int q = path.indexOf('?');
      if (q >= 0) path = path.substring(0, q);
      int h = path.indexOf('#');
      if (h >= 0) path = path.substring(0, h);
      int slash = path.lastIndexOf('/');
      if (slash >= 0 && slash + 1 < path.length()) return Web.decode(path.substring(slash + 1));  // the name, as Uri has it
    }
    return url.replaceFirst("^https?://", "");
  }

  record Snapshot(String url, String original, String title) {}

  List<Snapshot> snapshot() {
    List<Snapshot> items = new ArrayList<>(entries.size());
    for (Entry e : entries) items.add(new Snapshot(e.url, e.original, title(e.title, e.url)));
    return List.copyOf(items);
  }

  int currentIndex() { return index; }
}
