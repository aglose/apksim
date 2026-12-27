package dev.apksim.webview;

import static dev.apksim.webview.Mac.*;
import java.lang.ref.Cleaner;
import java.lang.ref.WeakReference;
import java.nio.ByteBuffer;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
import java.util.function.Consumer;

/** The JNI page protocol, shared by the default runtime and ART. The two Mac classes
 * keep their own initialization, policy and the existing JNI symbol names. */
final class NativeBrowser implements BrowserProvider {
  private final AtomicLong ids = new AtomicLong(1);
  private final Map<Long, WeakReference<NativePage>> nativePages = new ConcurrentHashMap<>();
  private final Cleaner cleaner;
  private final String prefix;
  private final String name;
  private final Consumer<Long> released;

  NativeBrowser(String name, String prefix, Consumer<Long> released) {
    this.name = name;
    this.prefix = prefix;
    this.released = released;
    cleaner = Cleaner.create(r -> daemon(r, "apksim-webview-cleaner"));
    daemon(this::events, "apksim-webview").start();
  }

  @Override public String name() { return name; }
  @Override public String bridgePrefix() { return prefix; }

  private static Thread daemon(Runnable task, String name) {
    Thread t = new Thread(task, name);
    t.setDaemon(true);
    return t;
  }

  @Override public Page createPage(PageSpec spec, Listener listener) {
    long id = ids.incrementAndGet();
    NativePage page = new NativePage(id, listener);
    nativePages.put(id, new WeakReference<>(page));
    String[] handled = spec.handledSchemes() == null ? new String[0] : spec.handledSchemes().toArray(String[]::new);
    nativeCreate(id, spec.width(), spec.height(), spec.openWidth(), spec.openHeight(),
        spec.density(), spec.userAgent(), spec.dark(), handled, spec.beforePageId(), spec.profileId());
    return page;
  }

  void closePages() {
    for (var ref : nativePages.values()) {
      NativePage p = ref.get();
      if (p != null) p.close();
    }
  }

  private final class NativePage implements BrowserProvider.Page {
    final long id;
    final BrowserProvider.Listener listener;
    final Cleaner.Cleanable clean;
    final Map<Long, Consumer<String>> callbacks = new ConcurrentHashMap<>();
    volatile boolean closed;

    NativePage(long id, BrowserProvider.Listener listener) {
      this.id = id;
      this.listener = listener;
      long pageId = id;
      NativeBrowser owner = NativeBrowser.this;
      this.clean = cleaner.register(this, () -> {
        owner.nativePages.remove(pageId);
        owner.released.accept(pageId);
        nativeDestroy(pageId);
      });
    }

    @Override public long id() { return id; }
    @Override public void resize(int w, int h, int openW, boolean openH, float d) { if (!closed) nativeResize(id, w, h, openW, openH, d); }
    @Override public void room(boolean enough) { if (!closed && name.equals("webkit-linux")) nativeRoom(id, enough); }
    @Override public void shown(boolean v) { if (!closed) nativeShown(id, v); }
    @Override public void transparent(boolean t) { if (!closed) nativeTransparent(id, t); }
    @Override public void focus(boolean f) { if (!closed) nativeFocus(id, f); }

    @Override public void load(BrowserProvider.LoadRequest r) {
      if (!closed) {
        nativeLoad(id, r.token(), r.data(), r.mime(), r.baseUrl(), r.userAgent(), r.bridgeScript(),
            r.javaScriptEnabled(), r.dark(), r.formId(), r.historyItem(), r.anew(), r.headers(), r.defaultEncoding(), r.files());
      }
    }

    @Override public void post(long formId, byte[] urlUtf8, byte[] body) { if (!closed) nativePost(id, formId, urlUtf8, body); }
    @Override public void clearHistory() { if (!closed) nativeClearHistory(id); }
    @Override public void stop(long token, boolean report) { if (!closed) nativeStop(id, token, report); }
    @Override public void decide(long decision, boolean allow) { if (!closed) nativeDecide(id, decision, allow); }

    @Override public void evaluate(String script, boolean watch, Consumer<String> callback) {
      if (closed) {
        if (callback != null) callback.accept("null");
        return;
      }
      long key = callback == null ? 0 : ids.incrementAndGet();
      if (callback != null) callbacks.put(key, callback);
      nativeEvaluate(id, script, key, watch);
    }

    @Override public void call(long token, String script, boolean watch, boolean touch) { if (!closed) nativeCall(id, token, script, watch, touch); }
    @Override public void tap(long token, String script, float xCss, float yCss) { if (!closed) nativeTap(id, token, script, xCss, yCss); }
    @Override public void text(long token, int what, String text, int start, int length) { if (!closed) nativeText(id, token, what, text, start, length); }
    @Override public void command(long token, String name, String clip) { if (!closed) nativeCommand(id, token, name, clip); }
    @Override public void key(long token, boolean down, int code, String text, int modifiers, boolean repeat, String command, String clip) {
      if (!closed) nativeKey(id, token, down, code, text, modifiers, repeat, command, clip);
    }
    @Override public void answerBridge(long callId, String jsonResult) { nativeAnswer(callId, jsonResult); }
    @Override public void close() {
      if (closed) return;
      closed = true;
      callbacks.clear();
      clean.clean();
    }
  }

  private void events() {
    for (;;) {
      Object[] event = nativeNextEvent();
      long[] n = (long[]) event[0];
      String[] s = (String[]) event[1];
      int type = (int) n[0];
      long id = n[1], key = n[2];
      WeakReference<NativePage> ref = nativePages.get(id);
      NativePage page = ref == null ? null : ref.get();
      try {
        switch (type) {
          case BrowserProvider.EV_FRAME -> {
            try {
              if (page == null) {
                nativeFrameDone(id);
              } else {
                page.listener.onFrame(id, (int) n[2], (int) n[3], n[4], (ByteBuffer) event[2], () -> nativeFrameDone(id));
              }
            } finally {
              nativeFree(n[5], n[6]);
            }
          }
          case BrowserProvider.EV_EVAL -> {
            Consumer<String> cb = page == null ? null : page.callbacks.remove(key);
            if (cb != null) cb.accept(s.length > 0 ? s[0] : "null");
          }
          default -> {
            if (page != null) page.listener.onEvent(id, type, n, s);
            else if (type == EV_BRIDGE || type == EV_DIALOG && key != 0) nativeAnswer(key, null);
            else if (type == EV_POLICY) nativeDecide(id, key, false);
            else if (type == EV_TASK || type == EV_WEB_TASK) nativeTaskEnd(key, -1102);
            else if (type == EV_TASK_GONE) Mac.taskGone(key);
          }
        }
      } catch (Throwable t) {
        System.err.println("[apksim] webview: event " + type + ": " + t);
      }
    }
  }
}
