package dev.apksim.webrtc;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.SurfaceTexture;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.TextureView;
import android.widget.FrameLayout;
import android.widget.TextView;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;
import org.webrtc.CapturerObserver;
import org.webrtc.DefaultVideoDecoderFactory;
import org.webrtc.EglBase;
import org.webrtc.EglRenderer;
import org.webrtc.GlRectDrawer;
import org.webrtc.JavaI420Buffer;
import org.webrtc.MediaStreamTrack;
import org.webrtc.PeerConnectionFactory;
import org.webrtc.RTCStats;
import org.webrtc.RtpTransceiver;
import org.webrtc.SessionDescription;
import org.webrtc.SurfaceViewRenderer;
import org.webrtc.VideoFrame;
import org.webrtc.VideoSink;
import org.webrtc.VideoSource;

/**
 * Plays H.264 from a peer connection across the whole window: from a second connection in this app that sends a clip
 * (no server or network needed), or from a WHEP server (webrtc://whep?url=...). The text at the bottom has the
 * connection's state and libwebrtc's own count of decoded frames, codec and decoder. A TextureView and an EglRenderer
 * show it, or with webrtc://loopback?rotation=90&mirror=true, whose frames are sent with that rotation, libwebrtc's
 * SurfaceViewRenderer.
 */
public final class MainActivity extends Activity {
  private static final boolean LOADED = load();

  private final Handler main = new Handler(Looper.getMainLooper());
  private final ExecutorService io = Executors.newSingleThreadExecutor();
  private ScheduledExecutorService camera;
  private EglBase egl;
  private EglRenderer renderer;
  private SurfaceViewRenderer stock;
  private FrameLayout root;
  private PeerConnectionFactory factory;
  private VideoSource source;
  private Peer receiver, sender;
  private TextView status;
  private String error;

  private static boolean load() {
    System.loadLibrary("jingle_peerconnection_so");
    return true;
  }

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    PeerConnectionFactory.initialize(PeerConnectionFactory.InitializationOptions.builder(getApplicationContext())
        .createInitializationOptions());
    egl = EglBase.create();
    renderer = new EglRenderer("video");
    renderer.init(egl.getEglBaseContext(), EglBase.CONFIG_PLAIN, new GlRectDrawer());
    TextureView video = new TextureView(this);
    video.setSurfaceTextureListener(new TextureView.SurfaceTextureListener() {
      @Override public void onSurfaceTextureAvailable(SurfaceTexture s, int w, int h) { renderer.createEglSurface(s); }
      @Override public void onSurfaceTextureSizeChanged(SurfaceTexture s, int w, int h) {}
      @Override public void onSurfaceTextureUpdated(SurfaceTexture s) {}

      @Override
      public boolean onSurfaceTextureDestroyed(SurfaceTexture s) {
        renderer.releaseEglSurface(() -> {});
        return true;
      }
    });
    status = new TextView(this);
    status.setBackgroundColor(Color.BLACK);
    status.setTextColor(Color.WHITE);
    root = new FrameLayout(this);
    root.addView(video);
    root.addView(status, new FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM));
    setContentView(root);
    start(getIntent());
    report();
  }

  @Override
  protected void onNewIntent(Intent intent) {
    super.onNewIntent(intent);
    stop();
    start(intent);
  }

  @Override
  protected void onDestroy() {
    main.removeCallbacksAndMessages(null);
    stop();
    renderer.release();
    egl.release();
    io.shutdownNow();
    super.onDestroy();
  }

  private void start(Intent intent) {
    Uri uri = intent.getData();
    error = null;
    PeerConnectionFactory.Options options = new PeerConnectionFactory.Options();
    options.networkIgnoreMask = 0;  // loopback too, so that a container without a network connects
    try {
      PeerConnectionFactory.Builder builder = PeerConnectionFactory.builder().setOptions(options)
          .setVideoDecoderFactory(new DefaultVideoDecoderFactory(egl.getEglBaseContext()));
      if (uri != null && "whep".equals(uri.getHost())) {
        factory = builder.createPeerConnectionFactory();
        whep(uri.toString().substring(uri.toString().indexOf("url=") + 4));
      } else {
        try (InputStream clip = getResources().openRawResource(R.raw.pattern)) {
          factory = builder.setVideoEncoderFactory(ClipEncoder.factory(clip.readAllBytes())).createPeerConnectionFactory();
        }
        if (uri == null) {
          loopback(renderer, 0);
        } else {
          stock = new SurfaceViewRenderer(this);
          stock.init(egl.getEglBaseContext(), null);
          stock.setMirror(uri.getBooleanQueryParameter("mirror", false));
          root.addView(stock, 1);  // over the TextureView, under the text
          loopback(stock, Integer.parseInt(uri.getQueryParameter("rotation")));
        }
      }
    } catch (Exception e) {
      fail(e.toString());
    }
  }

  private void fail(String message) {
    main.post(() -> error = message);
  }

  private void loopback(VideoSink video, int rotation) {
    receiver = new Peer(factory, video, c -> main.post(() -> { if (sender != null) sender.connection.addIceCandidate(c); }), this::fail);
    sender = new Peer(factory, null, c -> main.post(() -> { if (receiver != null) receiver.connection.addIceCandidate(c); }), this::fail);
    source = factory.createVideoSource(false);
    sender.connection.addTrack(factory.createVideoTrack("clip", source));
    CapturerObserver out = source.getCapturerObserver();
    out.onCapturerStarted(true);
    camera = Executors.newSingleThreadScheduledExecutor();
    // The pictures themselves never leave: ClipEncoder sends a frame of the clip for each.
    camera.scheduleAtFixedRate(() -> {
      VideoFrame frame = new VideoFrame(JavaI420Buffer.allocate(ClipEncoder.WIDTH, ClipEncoder.HEIGHT), rotation, System.nanoTime());
      out.onFrameCaptured(frame);
      frame.release();
    }, 0, 1000 / ClipEncoder.FPS, TimeUnit.MILLISECONDS);
    Peer from = sender, to = receiver;
    from.offer(offer -> to.answer(offer, from::remote));
  }

  private void whep(String url) {
    Peer peer = receiver = new Peer(factory, renderer, c -> {}, this::fail);
    peer.connection.addTransceiver(MediaStreamTrack.MediaType.MEDIA_TYPE_VIDEO,
        new RtpTransceiver.RtpTransceiverInit(RtpTransceiver.RtpTransceiverDirection.RECV_ONLY));
    // One request with every candidate in the offer.
    peer.gathered = () -> io.execute(() -> {
      try {
        HttpURLConnection http = (HttpURLConnection) new URL(url).openConnection();
        http.setRequestMethod("POST");
        http.setRequestProperty("Content-Type", "application/sdp");
        http.setDoOutput(true);
        try (OutputStream body = http.getOutputStream()) {
          body.write(peer.connection.getLocalDescription().description.getBytes(StandardCharsets.UTF_8));
        }
        try (InputStream in = http.getInputStream()) {
          peer.remote(new SessionDescription(SessionDescription.Type.ANSWER, new String(in.readAllBytes(), StandardCharsets.UTF_8)));
        }
      } catch (Exception e) {
        fail(e.toString());
      }
    });
    peer.offer(offer -> {});
  }

  private void stop() {
    if (camera != null) camera.shutdownNow();
    Peer[] peers = {sender, receiver};
    sender = receiver = null;
    for (Peer p : peers) if (p != null) p.connection.dispose();
    if (source != null) source.dispose();
    if (factory != null) factory.dispose();
    if (stock != null) {
      root.removeView(stock);
      stock.release();
    }
    stock = null;
    camera = null;
    source = null;
    factory = null;
  }

  private void report() {
    Peer peer = receiver;
    if (peer != null) {
      peer.connection.getStats(stats -> {
        Object frames = 0, codec = null, decoder = null;
        for (RTCStats s : stats.getStatsMap().values()) {
          if (!s.getType().equals("inbound-rtp")) continue;
          frames = s.getMembers().get("framesDecoded");
          decoder = s.getMembers().get("decoderImplementation");
          RTCStats c = stats.getStatsMap().get(String.valueOf(s.getMembers().get("codecId")));
          if (c != null) codec = c.getMembers().get("mimeType");
        }
        String text = "ice=" + peer.state + " framesDecoded=" + frames + " codec=" + codec + " decoder=" + decoder;
        main.post(() -> status.setText(error == null ? text : text + " error=" + error));
      });
    }
    main.postDelayed(this::report, 500);
  }
}
