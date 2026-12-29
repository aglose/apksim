package android.webkit;

import android.os.Handler;
import android.os.Looper;
import java.util.ArrayDeque;

/** A message port pair, either in-app or entangled with a WKWebView JS MessagePort. */
public abstract class WebMessagePort {
  WebMessagePort() {}
  public abstract void close();
  public abstract void postMessage(WebMessage message);
  public abstract void setWebMessageCallback(WebMessageCallback callback);
  public abstract void setWebMessageCallback(WebMessageCallback callback, Handler handler);

  public abstract static class WebMessageCallback {
    public void onMessage(WebMessagePort port, WebMessage message) {}
  }

  static WebMessagePort[] pair() {
    End a = new End(), b = new End();
    a.peer = b;
    b.peer = a;
    return new WebMessagePort[]{a, b};
  }

  static WebMessagePort remote(WebView view, int gen, int portId) {
    End a = new End();
    a.attachRemote(view, gen, portId);
    return a;
  }

  private static native void nativePost(WebView view, int gen, int portId, String data, WebMessagePort[] ports);
  private static native void nativeClose(WebView view, int gen, int portId);

  static final class End extends WebMessagePort {
    private final ArrayDeque<WebMessage> waiting = new ArrayDeque<>();
    private volatile End peer;
    private volatile WebView remoteView;
    private volatile int remoteGen, remoteId;
    private volatile boolean closed, transferred;
    private WebMessageCallback callback;
    private Handler handler;

    synchronized void attachRemote(WebView view, int gen, int portId) {
      remoteView = view;
      remoteGen = gen;
      remoteId = portId;
    }

    synchronized boolean canTransfer() {
      return !closed && !transferred && callback == null;
    }

    synchronized Object[] transferToJs(WebView view, int gen, int portId) {
      if (closed || transferred) throw new IllegalStateException("Port is already closed or transferred");
      if (callback != null) throw new IllegalStateException("Port is already started");
      transferred = true;
      End p = peer;
      peer = null;
      WebMessage[] queued = waiting.isEmpty() ? null : waiting.toArray(new WebMessage[0]);
      waiting.clear();
      if (p != null) {
        synchronized (p) {
          if (!p.closed && !p.transferred) {
            p.peer = null;
            p.remoteView = view;
            p.remoteGen = gen;
            p.remoteId = portId;
          } else {
            p = null;
          }
        }
      }
      return new Object[]{p, queued};
    }

    @Override public void close() {
      WebView rv;
      int rg, ri;
      synchronized (this) {
        if (transferred) throw new IllegalStateException("Port is already transferred");
        if (closed) return;
        closed = true;
        peer = null;
        rv = remoteView;
        rg = remoteGen;
        ri = remoteId;
        remoteView = null;
        remoteGen = remoteId = 0;
        waiting.clear();
        callback = null;
        handler = null;
      }
      if (rv != null) nativeClose(rv, rg, ri);
    }

    @Override public void postMessage(WebMessage message) {
      if (message == null) throw new NullPointerException("message");
      End to;
      WebView rv;
      int rg, ri;
      synchronized (this) {
        if (closed || transferred) throw new IllegalStateException("Port is already closed or transferred");
        to = peer;
        rv = remoteView;
        rg = remoteGen;
        ri = remoteId;
      }
      if (rv != null) {
        nativePost(rv, rg, ri, message.getData(), message.getPorts());
      } else if (to != null) {
        to.receive(message);
      }
    }

    synchronized void receive(WebMessage message) {
      if (closed || transferred) return;
      if (peer == null && remoteView == null) return;
      if (callback == null) waiting.addLast(message);
      else deliver(message);
    }

    private void deliver(WebMessage message) {
      // Keep the callback with its chosen looper if the app replaces it
      // before dispatch. Closing the receiving port cancels pending work.
      WebMessageCallback listener = callback;
      Handler target = handler;
      target.post(() -> {
        if (!closed && !transferred && (peer != null || remoteView != null)) {
          listener.onMessage(this, message);
        }
      });
    }

    @Override public void setWebMessageCallback(WebMessageCallback callback) {
      setWebMessageCallback(callback, null);
    }

    @Override public synchronized void setWebMessageCallback(WebMessageCallback callback, Handler handler) {
      if (closed || transferred) throw new IllegalStateException("Port is already closed or transferred");
      if (peer == null && remoteView == null) return;
      this.callback = callback;
      this.handler = handler != null ? handler : new Handler(Looper.getMainLooper());
      if (callback != null) while (!waiting.isEmpty()) deliver(waiting.removeFirst());
    }
  }
}
