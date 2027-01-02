package dev.apksim.webrtc;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.SurfaceTexture;
import android.media.Image;
import android.media.ImageReader;
import android.media.MediaCodec;
import android.media.MediaCodecInfo;
import android.media.MediaCodecList;
import android.media.MediaFormat;
import android.media.MediaMetadataRetriever;
import android.media.MediaMuxer;
import android.net.Uri;
import android.opengl.GLES20;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.Surface;
import android.view.TextureView;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.TextView;
import java.io.File;
import java.nio.ByteBuffer;
import java.util.Arrays;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;
import org.webrtc.EglBase;
import org.webrtc.EglRenderer;
import org.webrtc.GlRectDrawer;
import org.webrtc.JavaI420Buffer;
import org.webrtc.PeerConnectionFactory;
import org.webrtc.SurfaceViewRenderer;
import org.webrtc.VideoFrame;
import org.webrtc.VideoSink;

/**
 * One still picture, ten times a second, through libwebrtc's renderers, as webrtc://views?rotation=90&mirror=true&flip=true
 * says: red, green, blue and yellow quarters with a white square in the middle. The window's quarters are
 * 0: an EglRenderer on a TextureView's SurfaceTexture, with no layout aspect ratio: all of the picture, stretched,
 * 1: a SurfaceViewRenderer, which gives its renderer the view's shape: cut to it (it cannot flip),
 * 2: an app's EglRenderer that makes a Surface of the SurfaceTexture it is given ({@link Wrapping}), given its view's shape,
 * 3, upper half: what a FrameListener of 0's got and what an EglRenderer drew into an encoder's Surface, in ImageViews that
 * stretch them; lower half: a square TextureView that the app turns itself, its frames without the rotation (which must
 * not be turned twice), and what an EglRenderer drew into an ImageReader's Surface, as a Flutter app's does.
 * scripts/webrtc-check.py compares each with where the picture's points belong.
 */
public final class ViewsActivity extends Activity {
  private static final int WIDTH = 640, HEIGHT = 360, SQUARE = 120;
  // Y, U, V in BT.709's limited range: red, green, blue, yellow, white.
  private static final int[][] YUV = {{63, 102, 240}, {173, 42, 26}, {32, 240, 118}, {219, 16, 138}, {235, 128, 128}};

  private final ScheduledExecutorService camera = Executors.newSingleThreadScheduledExecutor();
  private final JavaI420Buffer picture = picture();
  private EglBase egl;
  private EglRenderer stretched, cut, plain, forReader, forTexture;
  private ImageReader reader;
  private SurfaceTexture texture;
  private EglBase reading;
  private final Set<Long> sent = ConcurrentHashMap.newKeySet();
  private int textureFrames;
  private String asked = "", ordered = "", crowded = "";
  private SurfaceViewRenderer stock;
  private TextureView turnedByApp;
  private ImageView heard, encoded, read;
  private TextView status;
  private volatile int rotation;

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    PeerConnectionFactory.initialize(PeerConnectionFactory.InitializationOptions.builder(getApplicationContext())
        .createInitializationOptions());
    egl = EglBase.create();
    stretched = renderer(new EglRenderer("stretched"));
    cut = renderer(new Wrapping("cut"));
    plain = renderer(new EglRenderer("plain"));
    forReader = renderer(new EglRenderer("reader"));
    // Neither the picture's shape nor its size: wider than it is once turned, higher than it is otherwise.
    reader = ImageReader.newInstance(400, 480, PixelFormat.RGBA_8888, 3);
    reader.setOnImageAvailableListener(this::show, new Handler(Looper.getMainLooper()));
    forReader.createEglSurface(reader.getSurface());
    // One no view shows, which the app reads on this thread, in a context of its own. Told is how many frames came with their time.
    reading = EglBase.create();
    reading.createDummyPbufferSurface();
    reading.makeCurrent();
    int[] name = new int[1];
    GLES20.glGenTextures(1, name, 0);
    texture = new SurfaceTexture(name[0]);
    texture.setDefaultBufferSize(320, 240);
    texture.setOnFrameAvailableListener(t -> {
      t.updateTexImage();
      if (sent.remove(t.getTimestamp())) textureFrames++;
      tell();
    }, new Handler(Looper.getMainLooper()));
    forTexture = new EglRenderer("texture");
    forTexture.init(egl.getEglBaseContext(), EglBase.CONFIG_PLAIN, new GlRectDrawer(), true);
    forTexture.createEglSurface(texture);
    stock = new SurfaceViewRenderer(this);
    stock.init(egl.getEglBaseContext(), null);
    TextureView shaped = view(cut, false);
    shaped.addOnLayoutChangeListener((v, l, t, r, b, a, c, d, e) -> cut.setLayoutAspectRatio((r - l) / (float) (b - t)));
    heard = new ImageView(this);
    encoded = new ImageView(this);
    read = new ImageView(this);
    for (ImageView v : new ImageView[] {heard, encoded, read}) v.setScaleType(ImageView.ScaleType.FIT_XY);
    turnedByApp = view(plain, true);
    status = new TextView(this);
    status.setBackgroundColor(Color.BLACK);
    status.setTextColor(Color.WHITE);
    View[] views = {view(stretched, false), stock, shaped, heard, encoded, turnedByApp, read};
    ViewGroup root = new ViewGroup(this) {
      @Override
      protected void onMeasure(int w, int h) {
        super.onMeasure(w, h);
        for (int i = 0; i < views.length; i++) {
          int[] p = place(i, getMeasuredWidth(), getMeasuredHeight());
          views[i].measure(MeasureSpec.makeMeasureSpec(p[2], MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(p[3], MeasureSpec.EXACTLY));
        }
      }

      @Override
      protected void onLayout(boolean changed, int l, int t, int r, int b) {
        for (int i = 0; i < views.length; i++) {
          int[] p = place(i, r - l, b - t);
          views[i].layout(p[0], p[1], p[0] + p[2], p[1] + p[3]);
        }
      }
    };
    for (View v : views) root.addView(v);
    FrameLayout all = new FrameLayout(this);
    all.addView(root);
    all.addView(status, new FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM));
    setContentView(all);
    show(getIntent());
    camera.execute(() -> {
      String late, taken = "";
      try {
        late = lastWord();
        if (encodesSurfaces()) taken = " crowded encoder=" + movie(40, 10, 0, false, false).split(" ").length + " of 40";
      } catch (Exception e) {
        android.util.Log.e("views", "order", e);
        late = e.toString();
      }
      String l = " last word=" + late, t = taken;
      runOnUiThread(() -> {
        ordered = l;
        crowded = t;
        tell();
      });
    });
    camera.scheduleAtFixedRate(this::frame, 0, 100, TimeUnit.MILLISECONDS);
  }

  /** Where view [i] is in a window of [w] x [h]: x, y, width, height. The check has the same. */
  private static int[] place(int i, int w, int h) {
    int side = Math.min(w / 4, h / 5);
    return i == 3 || i == 4 ? new int[] {w / 2 + (i - 3) * (w / 4), h / 2, w / 4, h / 5}
        : i == 5 ? new int[] {w / 2, h * 7 / 10, side, side}
        : i == 6 ? new int[] {w / 2 + w / 4, h * 7 / 10, w / 4, h / 5}
        : new int[] {i % 2 * (w / 2), i / 2 * (h / 2), w / 2, i == 2 ? h * 2 / 5 : h / 2};
  }

  @Override
  protected void onNewIntent(Intent intent) {
    super.onNewIntent(intent);
    show(intent);
  }

  @Override
  protected void onDestroy() {
    camera.shutdown();
    try {
      camera.awaitTermination(5, TimeUnit.SECONDS);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    }
    for (EglRenderer r : new EglRenderer[] {stretched, cut, plain, forReader, forTexture}) r.release();
    reader.close();
    texture.release();
    reading.release();
    stock.release();
    egl.release();
    picture.release();
    super.onDestroy();
  }

  private void show(Intent intent) {
    Uri uri = intent.getData();
    int degrees = Integer.parseInt(uri.getQueryParameter("rotation"));
    boolean mirror = uri.getBooleanQueryParameter("mirror", false), flip = uri.getBooleanQueryParameter("flip", false);
    for (EglRenderer r : new EglRenderer[] {stretched, cut, forReader}) {
      r.setMirror(mirror);
      r.setMirrorVertically(flip);
    }
    cut.clearImage();
    stock.setMirror(mirror);
    turnedByApp.setRotation(degrees);
    rotation = degrees;
    encoded.setImageBitmap(null);
    boolean surfaces = encodesSurfaces();  // not on apksim without --gles on
    asked = "views rotation=" + degrees + " mirror=" + mirror + " flip=" + flip + (surfaces ? "" : " no encoder Surface");
    tell();
    if (!surfaces) return;
    camera.execute(() -> {
      Bitmap b;
      try {
        b = encoded(degrees, mirror, flip);
      } catch (Exception e) {
        android.util.Log.e("views", "no movie", e);
        return;
      }
      runOnUiThread(() -> encoded.setImageBitmap(b));
    });
  }

  private void tell() {
    status.setText(asked + " texture frames=" + textureFrames + ordered + crowded);
  }

  /** A frame that takes its time to convert. */
  private final class Slow implements VideoFrame.Buffer {
    private final CountDownLatch begun = new CountDownLatch(1);

    private JavaI420Buffer slowly() {
      begun.countDown();
      android.os.SystemClock.sleep(300);
      return picture;
    }

    @Override public int getWidth() { return WIDTH; }
    @Override public int getHeight() { return HEIGHT; }
    @Override public void retain() {}
    @Override public void release() {}
    @Override public VideoFrame.I420Buffer toI420() { return slowly().toI420(); }
    @Override public VideoFrame.Buffer cropAndScale(int x, int y, int w, int h, int toW, int toH) { return slowly().cropAndScale(x, y, w, h, toW, toH); }
  }

  /**
   * clearImage, and what an app draws once releaseEglSurface has called back, come after a frame that was being drawn at the
   * time: libwebrtc does all three on one thread. "ok", or what an ImageReader had last instead.
   */
  private String lastWord() throws Exception {
    EglRenderer renderer = renderer(new EglRenderer("order"));
    String wrong = "ok";
    try (ImageReader last = ImageReader.newInstance(320, 180, PixelFormat.RGBA_8888, 3)) {
      renderer.createEglSurface(last.getSurface());
      for (boolean release : new boolean[] {false, true}) {
        Slow slow = new Slow();
        Thread sender = new Thread(() -> renderer.onFrame(new VideoFrame(slow, 0, System.nanoTime())), "order");
        sender.start();
        if (!slow.begun.await(5, TimeUnit.SECONDS)) throw new Exception("no frame was drawn");
        if (release) {
          CountDownLatch gone = new CountDownLatch(1);
          renderer.releaseEglSurface(gone::countDown);
          if (!gone.await(5, TimeUnit.SECONDS)) throw new Exception("not released");
          android.graphics.Canvas canvas = last.getSurface().lockCanvas(null);
          canvas.drawColor(Color.MAGENTA);
          last.getSurface().unlockCanvasAndPost(canvas);
        } else {
          renderer.clearImage(0, 1, 0, 1);
        }
        sender.join();
        Thread.sleep(300);
        try (Image image = last.acquireLatestImage()) {
          ByteBuffer p = image == null ? null : image.getPlanes()[0].getBuffer();  // its corner, red in the frame (or blue: apksim on a Mac)
          int seen = p == null ? 0 : Color.rgb(p.get(0) & 255, p.get(1) & 255, p.get(2) & 255);
          if (wrong.equals("ok") && seen != (release ? Color.MAGENTA : Color.GREEN)) wrong = (release ? "release: " : "clear: ") + Integer.toHexString(seen);
        }
      }
    } finally {
      renderer.release();
    }
    return wrong;
  }

  private void show(ImageReader from) {
    try (Image image = from.acquireLatestImage()) {
      if (image == null) return;
      Image.Plane plane = image.getPlanes()[0];
      Bitmap b = Bitmap.createBitmap(plane.getRowStride() / plane.getPixelStride(), image.getHeight(), Bitmap.Config.ARGB_8888);
      b.copyPixelsFromBuffer(plane.getBuffer());
      read.setImageBitmap(Bitmap.createBitmap(b, 0, 0, image.getWidth(), image.getHeight()));
    }
  }

  /** createEglSurface and clearImage call the other overload, which is no way back to them in libwebrtc's own class. */
  private static final class Wrapping extends EglRenderer {
    private Surface made;

    Wrapping(String name) {
      super(name);
    }

    @Override
    public void createEglSurface(SurfaceTexture texture) {
      made = new Surface(texture);
      super.createEglSurface(made);
    }

    @Override
    public void releaseEglSurface(Runnable done) {
      super.releaseEglSurface(() -> {
        made.release();
        done.run();
      });
    }

    @Override
    public void clearImage() {
      super.clearImage(0, 0, 0, 1);
    }
  }

  private EglRenderer renderer(EglRenderer r) {
    r.init(egl.getEglBaseContext(), EglBase.CONFIG_PLAIN, new GlRectDrawer());
    return r;
  }

  private TextureView view(EglRenderer renderer, boolean bySurface) {
    TextureView view = new TextureView(this);
    view.setSurfaceTextureListener(new TextureView.SurfaceTextureListener() {
      private Surface surface;

      @Override
      public void onSurfaceTextureAvailable(SurfaceTexture s, int w, int h) {
        if (bySurface) renderer.createEglSurface(surface = new Surface(s));
        else renderer.createEglSurface(s);
      }

      @Override public void onSurfaceTextureSizeChanged(SurfaceTexture s, int w, int h) {}
      @Override public void onSurfaceTextureUpdated(SurfaceTexture s) {}

      @Override
      public boolean onSurfaceTextureDestroyed(SurfaceTexture s) {
        CountDownLatch gone = new CountDownLatch(1);
        renderer.releaseEglSurface(gone::countDown);
        try {
          gone.await(5, TimeUnit.SECONDS);
        } catch (InterruptedException e) {
          Thread.currentThread().interrupt();
        }
        if (surface != null) surface.release();
        return true;
      }
    });
    return view;
  }

  private void frame() {
    stretched.addFrameListener((Bitmap b) -> runOnUiThread(() -> heard.setImageBitmap(b)), 0.5f);
    draw(rotation, System.nanoTime(), stretched, stock, cut, forReader);
    draw(0, System.nanoTime(), plain);
    long time = System.nanoTime();
    sent.add(time);
    draw(rotation, time, forTexture);
  }

  private static boolean encodesSurfaces() {
    for (MediaCodecInfo codec : new MediaCodecList(MediaCodecList.REGULAR_CODECS).getCodecInfos()) {
      if (!codec.isEncoder() || !Arrays.asList(codec.getSupportedTypes()).contains(MediaFormat.MIMETYPE_VIDEO_AVC)) continue;
      for (int format : codec.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC).colorFormats) {
        if (format == MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface) return true;
      }
    }
    return false;
  }

  /** The first picture of a movie an EglRenderer drew into an encoder's Surface, if its pictures have the frames' times. */
  private Bitmap encoded(int degrees, boolean mirror, boolean flip) throws Exception {
    String times = movie(3, 50, degrees, mirror, flip);
    if (!times.equals("0 100000 200000 ")) throw new Exception("pictures at " + times);
    MediaMetadataRetriever movie = new MediaMetadataRetriever();
    movie.setDataSource(new File(getCacheDir(), "views.mp4").getPath());
    Bitmap first = movie.getFrameAtTime(0);
    movie.release();
    return first;
  }

  /** Draws [frames], one every [ms], before anything takes the encoder's packets; the times of those that are in the movie. */
  private String movie(int frames, long ms, int degrees, boolean mirror, boolean flip) throws Exception {
    MediaFormat format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, 320, 240);
    format.setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface);
    format.setInteger(MediaFormat.KEY_BIT_RATE, 1_000_000);
    format.setInteger(MediaFormat.KEY_FRAME_RATE, 10);
    format.setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1);
    MediaCodec codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC);
    codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE);
    Surface input = codec.createInputSurface();
    codec.start();
    EglRenderer renderer = new EglRenderer("encoder");
    renderer.init(egl.getEglBaseContext(), EglBase.CONFIG_RECORDABLE, new GlRectDrawer(), true);
    renderer.setMirror(mirror);
    renderer.setMirrorVertically(flip);
    renderer.createEglSurface(input);
    for (int i = 0; i < frames; i++) {
      draw(degrees, i * 100_000_000L, renderer);
      Thread.sleep(ms);  // libwebrtc draws on a thread of its own, which skips a frame that has a newer one behind it
    }
    codec.signalEndOfInputStream();
    File file = new File(getCacheDir(), "views.mp4");
    MediaMuxer muxer = new MediaMuxer(file.getPath(), MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4);
    MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
    StringBuilder times = new StringBuilder();
    int track = -1;
    while ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) == 0) {
      int out = codec.dequeueOutputBuffer(info, 5_000_000);
      if (out == MediaCodec.INFO_TRY_AGAIN_LATER) throw new Exception("nothing from the encoder in 5 s");
      if (out == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
        track = muxer.addTrack(codec.getOutputFormat());
        muxer.start();
      }
      if (out < 0) continue;
      if (info.size > 0 && (info.flags & MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0) {
        times.append(info.presentationTimeUs).append(' ');
        muxer.writeSampleData(track, codec.getOutputBuffer(out), info);
      }
      codec.releaseOutputBuffer(out, false);
    }
    renderer.release();
    codec.release();
    input.release();
    muxer.stop();
    muxer.release();
    return times.toString();
  }

  private void draw(int degrees, long timeNs, VideoSink... to) {
    picture.retain();
    VideoFrame frame = new VideoFrame(picture, degrees, timeNs);
    for (VideoSink s : to) s.onFrame(frame);
    frame.release();
  }

  private static JavaI420Buffer picture() {
    System.loadLibrary("jingle_peerconnection_so");
    JavaI420Buffer b = JavaI420Buffer.allocate(WIDTH, HEIGHT);
    ByteBuffer[] planes = {b.getDataY(), b.getDataU(), b.getDataV()};
    int[] strides = {b.getStrideY(), b.getStrideU(), b.getStrideV()};
    for (int p = 0; p < 3; p++) {
      int step = p == 0 ? 1 : 2;
      for (int y = 0; y < HEIGHT; y += step) {
        for (int x = 0; x < WIDTH; x += step) {
          boolean square = Math.abs(2 * x + 1 - WIDTH) < SQUARE && Math.abs(2 * y + 1 - HEIGHT) < SQUARE;
          int colour = square ? 4 : (x < WIDTH / 2 ? 0 : 1) + (y < HEIGHT / 2 ? 0 : 2);
          planes[p].put(y / step * strides[p] + x / step, (byte) YUV[colour][p]);
        }
      }
    }
    return b;
  }
}
