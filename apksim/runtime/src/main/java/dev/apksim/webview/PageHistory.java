package dev.apksim.webview;

import android.graphics.Bitmap;
import android.webkit.WebBackForwardList;
import android.webkit.WebHistoryItem;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * The pages a WebView can go back and forward to. WebKit has a list of its own, but none of the app's texts and none of the pages
 * that failed are in it, which a device's has: so this is the list, and an entry knows WebKit's item for its page where there is one.
 */
final class PageHistory {
  /** Chromium's kMaxEntryCount. */
  private static final int MOST = 50;
  private static final int VERSION = 1;

  /** loadDataWithBaseURL's, to be loaded again. */
  record Text(byte[] data, String mime, String base, String history, boolean needsWeb) {}

  static final class Entry {
    String url;
    String original;
    String title = "";
    long item;   // WebKit's, by webview.m's number for it; 0: none, or not any more
    Text text;   // it is one
    long document;  // the page it is a place in: others with its number are reached without a load
    boolean moved;  // the page went there in itself: from anywhere else that is an ordinary address, whatever the page had come by
    boolean failed;  // its load did, and it has an error page
    long form;   // it is what a server answered to a form: the decision that let it go (SimWebView.pageForm); -1: what was sent is not there any more
  }

  private final List<Entry> entries = new ArrayList<>();
  private int index = -1;
  private long last;  // the item WebKit was last said to be at

  Entry current() {
    return at(index);
  }

  /** The entry `steps` from `from`, or from the current one where that is null or gone; null: there is none. */
  Entry from(Entry from, int steps) {
    int i = entries.indexOf(from);
    long to = (long) (i < 0 ? index : i) + steps;
    return index < 0 || to < 0 || to >= entries.size() ? null : entries.get((int) to);
  }

  private Entry at(int i) {
    return i < 0 || i >= entries.size() ? null : entries.get(i);
  }

  /**
   * The entry of the page that has come, now the current one. `app`: by a load of the app's, which had asked for `asked`, or for
   * `target`: that entry, or the current one (reload()). `item`: WebKit's for it, 0 for a text; `replaced`: WebKit has dropped the item
   * it was at, so a page has put another in its own place.
   */
  Entry arrived(boolean app, Entry target, String asked, long item, boolean replaced) {
    Entry known = null, now = current();
    for (Entry e : entries) if (item != 0 && e.item == item) known = e;
    Entry at;
    if (app) {
      if (entries.contains(target) && (known == null || known == target || target.item == 0)) at = target;
      else if (target != null && known != null) at = known;  // the move before that one, which was stopped too late
      // WebKit has no second item for the address it is at, though to the app a text or a failure came between.
      else if (now != null && item != 0 && (known == now || now.item == 0 && now.text == null && now.url.equals(asked))) at = now;
      else at = push();
    } else if (known != null && now != null && now.item == 0 && item == last) {
      at = now;  // from a text, which has no item, location.replace() takes that of the page before it
    } else if (known != null) {
      at = known;  // history.back(), or location.replace() and replaceState(), which keep the item
    } else {
      at = replaced && now != null ? now : push();
    }
    if (known != null && known != at) known.item = 0;
    at.item = item;
    if (item != 0) last = item;
    index = entries.indexOf(at);
    return at;
  }

  /** The entry of a load that failed, whose error page has a place in the list on a device too. */
  Entry failed(Entry target, String url) {
    Entry now = current();
    Entry at = entries.contains(target) ? target : now != null && now.text == null && now.url.equals(url) ? now : push();
    index = entries.indexOf(at);
    at.url = url;
    if (!at.failed) at.title = "";  // else it has its error page's already
    at.failed = true;
    at.text = null;
    at.moved = false;
    if (at.form != 0) at.item = 0;  // which would post again, and the entry may be an ordinary one now
    if (at.original == null) at.original = url;
    return at;
  }

  /** A new one after the current, in place of all that were. */
  private Entry push() {
    entries.subList(index + 1, entries.size()).clear();
    if (entries.size() == MOST) entries.remove(0);
    Entry e = new Entry();
    entries.add(e);
    index = entries.size() - 1;
    return e;
  }

  /** The current one alone stays. */
  void clear() {
    Entry now = current();
    entries.clear();
    if (now != null) entries.add(now);
    index = entries.size() - 1;
  }

  /** WebKit's list has gone with its page. `forms`: and webview.m's `forms`, too. */
  void forgetItems(boolean forms) {
    for (Entry e : entries) {
      e.item = 0;
      if (forms && e.form != 0) e.form = -1;
    }
    last = 0;
  }

  /** null: there is nothing to save. */
  byte[] save() {
    if (index < 0) return null;
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    try (DataOutputStream out = new DataOutputStream(bytes)) {
      out.writeInt(VERSION);
      out.writeInt(index);
      out.writeInt(entries.size());
      for (Entry e : entries) {
        write(out, e.url);
        write(out, e.original);
        write(out, e.title);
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

  /** False, and nothing done, where that is not what save() wrote. */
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
    write(out, s.getBytes(StandardCharsets.UTF_8));  // writeUTF ends at 64 KB, which a data: address may pass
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

  /** What the app gets: as it is now, whatever comes. */
  WebBackForwardList copy() {
    List<Item> items = new ArrayList<>();
    for (Entry e : entries) items.add(new Item(e.url, e.original, title(e.title, e.url)));
    return new Copy(List.copyOf(items), index);
  }

  /** A page without a title has its address for one, as on a device. */
  static String title(String title, String url) {
    if (!title.isEmpty()) return title;
    String file = url.regionMatches(true, 0, "file:", 0, 5) ? android.net.Uri.parse(url).getLastPathSegment() : null;
    return file != null ? file : url.replaceFirst("^https?://", "");
  }

  private static final class Copy extends WebBackForwardList {
    private final List<Item> items;
    private final int index;

    Copy(List<Item> items, int index) {
      this.items = items;
      this.index = index;
    }

    // Robolectric's instrumented class has this, which javac does not see.
    public Object $$robo$getData() {
      return RoboData.of(this);
    }

    @Override public WebHistoryItem getCurrentItem() { return getItemAtIndex(index); }
    @Override public int getCurrentIndex() { return index; }
    @Override public int getSize() { return items.size(); }
    @Override public WebHistoryItem getItemAtIndex(int i) { return i < 0 || i >= items.size() ? null : items.get(i); }
    @Override protected WebBackForwardList clone() { return new Copy(items, index); }
  }

  private static final class Item extends WebHistoryItem {
    private final String url;
    private final String original;
    private final String title;

    Item(String url, String original, String title) {
      this.url = url;
      this.original = original;
      this.title = title;
    }

    public Object $$robo$getData() {
      return RoboData.of(this);
    }

    @Override public int getId() { return -1; }  // Chromium's answer to this deprecated one
    @Override public String getUrl() { return url; }
    @Override public String getOriginalUrl() { return original; }
    @Override public String getTitle() { return title; }
    @Override public Bitmap getFavicon() { return null; }
    @Override protected WebHistoryItem clone() { return new Item(url, original, title); }
  }
}
