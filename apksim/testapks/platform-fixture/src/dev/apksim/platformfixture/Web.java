package dev.apksim.platformfixture;

import static dev.apksim.platformfixture.Part.log;

import android.app.Activity;
import android.net.http.HttpEngine;
import android.net.http.UploadDataProvider;
import android.net.http.UploadDataSink;
import android.net.http.UrlRequest;
import android.os.Bundle;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.URL;
import java.nio.ByteBuffer;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;

/** The platform's HTTP client against the server whose address is the name of the extra: a page, a redirect, an upload, an error, a cancel. */
public class Web extends Activity {
  private final ExecutorService on = Executors.newSingleThreadExecutor();
  private HttpEngine engine;

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    String server = getIntent().getExtras().keySet().iterator().next(); // --ez URL true: the engine takes no text extras
    engine = new HttpEngine.Builder(this).setUserAgent("fixture/1").build();
    new Thread(() -> {
      try {
        log("page " + ask(server + "/page", null, false));
        log("packed " + ask(server + "/packed", null, false));
        log("moved " + ask(server + "/moved", null, false));
        log("sent " + ask(server + "/echo", "a body of some bytes", false));
        log("sent on " + ask(server + "/again", "kept over a redirect", false));
        log("missing " + ask(server + "/missing", null, false));
        log("canceled " + ask(server + "/slow", null, true));
        BufferedReader in = new BufferedReader(new InputStreamReader(engine.openConnection(new URL(server + "/page")).getInputStream()));
        log("connection " + in.readLine());
        engine.shutdown();
        log("down");
      } catch (Exception e) { log("failed " + e); }
      runOnUiThread(this::finish);
    }).start();
  }

  private String ask(String url, String body, boolean cancel) throws InterruptedException {
    BlockingQueue<String> said = new LinkedBlockingQueue<>();
    UrlRequest.Builder b = engine.newUrlRequestBuilder(url, on, new More.Said(said));
    if (body != null) b.addHeader("Content-Type", "text/plain").setUploadDataProvider(new UploadDataProvider() {
      private int at;
      @Override public long getLength() { return body.length(); }
      @Override public void read(UploadDataSink sink, ByteBuffer to) {
        int n = Math.min(7, body.length() - at);
        to.put(body.substring(at, at + n).getBytes());
        at += n;
        sink.onReadSucceeded(false);
      }
      @Override public void rewind(UploadDataSink sink) { at = 0; sink.onRewindSucceeded(); }
    }, on);
    UrlRequest r = b.build();
    r.start();
    if (cancel) { Thread.sleep(200); r.cancel(); }
    return said.poll(10, TimeUnit.SECONDS) + " " + r.isDone();
  }
}
