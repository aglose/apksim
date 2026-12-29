package android.webkit;

import android.os.Handler;
import android.os.Looper;
import java.util.ArrayDeque;

/** A pair of ports inside the guest. The browser provider has no page endpoint. */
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

  private static final class End extends WebMessagePort {
    private final ArrayDeque<WebMessage> waiting = new ArrayDeque<>();
    private volatile End peer;
    private WebMessageCallback callback;
    private Handler handler;

    @Override public synchronized void close() {
      peer = null;
      waiting.clear();
      callback = null;
      handler = null;
    }

    @Override public void postMessage(WebMessage message) {
      End to = peer;
      if (to != null) to.receive(message);
    }

    private synchronized void receive(WebMessage message) {
      if (peer == null) return;
      if (callback == null) waiting.addLast(message);
      else deliver(message);
    }

    private void deliver(WebMessage message) {
      // Keep the callback with its chosen looper if the app replaces it
      // before dispatch. Closing the receiving port cancels pending work.
      WebMessageCallback listener = callback;
      handler.post(() -> {
        if (peer != null) listener.onMessage(this, message);
      });
    }

    @Override public void setWebMessageCallback(WebMessageCallback callback) {
      setWebMessageCallback(callback, null);
    }

    @Override public synchronized void setWebMessageCallback(WebMessageCallback callback, Handler handler) {
      if (peer == null) return;
      this.callback = callback;
      this.handler = handler != null ? handler : new Handler(Looper.getMainLooper());
      if (callback != null) while (!waiting.isEmpty()) deliver(waiting.removeFirst());
    }
  }
}
