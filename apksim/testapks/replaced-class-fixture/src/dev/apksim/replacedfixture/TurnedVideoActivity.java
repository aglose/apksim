package dev.apksim.replacedfixture;

import android.app.Activity;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.media.Image;
import android.media.MediaCodec;
import android.media.MediaCodecInfo;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.media.MediaMuxer;
import android.os.Bundle;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.TextureView;
import android.view.View;
import android.widget.FrameLayout;
import java.io.File;
import java.nio.ByteBuffer;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/**
 * A movie recorded with the phone held another way (MediaFormat.KEY_ROTATION, which MediaExtractor gives and a player hands to
 * its decoder) is upright in a SurfaceView, as in a TextureView: each quarter of the picture has its own colour. The movie is
 * made here, by an encoder and MediaMuxer.setOrientationHint.
 */
public class TurnedVideoActivity extends Activity {
  private static final int WIDTH = 320, HEIGHT = 240, PICTURES = 6;
  private static final int[] CORNERS = {Color.RED, Color.GREEN, Color.BLUE, Color.WHITE};  // from the top left, by rows
  /** The same as Y, U and V, BT.601 limited range. */
  private static final int[][] YUV = {{81, 90, 240}, {145, 54, 34}, {41, 240, 110}, {235, 128, 128}};
  private static final int VIEW_WIDTH = 211, VIEW_HEIGHT = 307;

  private FrameLayout root;

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    root = new FrameLayout(this);
    setContentView(root);
    new Thread(() -> {
      try {
        for (int degrees = 0; degrees < 360; degrees += 90) {
          File movie = movie(degrees);
          Say.line("turned " + degrees + ": in a SurfaceView " + shows(movie, degrees, true) + ", in a TextureView " + shows(movie, degrees, false));
        }
      } catch (Exception e) {
        Say.line("failed: " + e);
      }
      runOnUiThread(this::finishAndRemoveTask);
    }, "fixture-video").start();
  }

  private File movie(int degrees) throws Exception {
    MediaFormat format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, WIDTH, HEIGHT);
    format.setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible);
    format.setInteger(MediaFormat.KEY_BIT_RATE, 1_000_000);
    format.setInteger(MediaFormat.KEY_FRAME_RATE, 30);
    format.setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1);
    File file = new File(getCacheDir(), "turned.mp4");
    MediaMuxer muxer = new MediaMuxer(file.getPath(), MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4);
    muxer.setOrientationHint(degrees);
    MediaCodec codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC);
    codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE);
    codec.start();
    MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
    int track = -1;
    int fed = 0;
    while ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) == 0) {
      int in = fed <= PICTURES ? codec.dequeueInputBuffer(2000) : -1;
      if (in >= 0) {
        boolean end = fed == PICTURES;
        if (!end) picture(codec.getInputImage(in));
        codec.queueInputBuffer(in, 0, end ? 0 : WIDTH * HEIGHT * 3 / 2, fed++ * 33_333L, end ? MediaCodec.BUFFER_FLAG_END_OF_STREAM : 0);
      }
      int out = codec.dequeueOutputBuffer(info, 2000);
      if (out == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
        track = muxer.addTrack(codec.getOutputFormat());
        muxer.start();
      }
      if (out < 0) continue;
      if (info.size > 0 && (info.flags & MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0) muxer.writeSampleData(track, codec.getOutputBuffer(out), info);
      codec.releaseOutputBuffer(out, false);
    }
    codec.release();
    muxer.stop();
    muxer.release();
    return file;
  }

  private static void picture(Image image) {
    for (int p = 0; p < 3; p++) {
      Image.Plane plane = image.getPlanes()[p];
      int w = p == 0 ? WIDTH : WIDTH / 2, h = p == 0 ? HEIGHT : HEIGHT / 2;
      for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
          plane.getBuffer().put(y * plane.getRowStride() + x * plane.getPixelStride(), (byte) YUV[(x < w / 2 ? 0 : 1) + (y < h / 2 ? 0 : 2)][p]);
        }
      }
    }
  }

  private boolean shows(File movie, int degrees, boolean surfaceView) throws Exception {
    CountDownLatch up = new CountDownLatch(1);
    View[] view = new View[1];
    onUi(() -> {
      view[0] = surfaceView ? new SurfaceView(this) : new TextureView(this);
      if (view[0] instanceof SurfaceView) {
        ((SurfaceView) view[0]).getHolder().addCallback(new SurfaceHolder.Callback() {
          @Override public void surfaceCreated(SurfaceHolder holder) {}
          @Override public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) { up.countDown(); }
          @Override public void surfaceDestroyed(SurfaceHolder holder) {}
        });
      } else {
        ((TextureView) view[0]).setSurfaceTextureListener(new TextureView.SurfaceTextureListener() {
          @Override public void onSurfaceTextureAvailable(android.graphics.SurfaceTexture t, int width, int height) { up.countDown(); }
          @Override public void onSurfaceTextureSizeChanged(android.graphics.SurfaceTexture t, int width, int height) {}
          @Override public boolean onSurfaceTextureDestroyed(android.graphics.SurfaceTexture t) { return true; }
          @Override public void onSurfaceTextureUpdated(android.graphics.SurfaceTexture t) {}
        });
      }
      root.removeAllViews();
      root.addView(view[0], new FrameLayout.LayoutParams(VIEW_WIDTH, VIEW_HEIGHT));
    });
    if (!up.await(20, TimeUnit.SECONDS)) throw new Exception("no surface in 20 s");
    play(movie, view[0] instanceof SurfaceView ? ((SurfaceView) view[0]).getHolder().getSurface() : new Surface(((TextureView) view[0]).getSurfaceTexture()));
    // The view draws its picture itself here (on a device a SurfaceView's is a layer of its own).
    Bitmap b = Bitmap.createBitmap(VIEW_WIDTH, VIEW_HEIGHT, Bitmap.Config.ARGB_8888);
    onUi(() -> view[0].draw(new Canvas(b)));
    return cornersIn(b, degrees);
  }

  private static void play(File movie, Surface surface) throws Exception {
    MediaExtractor extractor = new MediaExtractor();
    extractor.setDataSource(movie.getPath());
    extractor.selectTrack(0);
    MediaFormat format = extractor.getTrackFormat(0);
    MediaCodec codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME));
    codec.configure(format, surface, null, 0);
    codec.start();
    MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
    boolean fed = false;
    while ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) == 0) {
      int in = fed ? -1 : codec.dequeueInputBuffer(2000);
      if (in >= 0) {
        ByteBuffer b = codec.getInputBuffer(in);
        int n = extractor.readSampleData(b, 0);
        fed = n < 0;
        codec.queueInputBuffer(in, 0, Math.max(n, 0), Math.max(extractor.getSampleTime(), 0), fed ? MediaCodec.BUFFER_FLAG_END_OF_STREAM : 0);
        extractor.advance();
      }
      int out = codec.dequeueOutputBuffer(info, 2000);
      if (out >= 0) codec.releaseOutputBuffer(out, true);
    }
    codec.release();
    extractor.release();
  }

  /** Whether each quarter of [b] has the colour of the picture's quarter that a turn of [degrees] clockwise brings there. */
  private static boolean cornersIn(Bitmap b, int degrees) {
    int w = b.getWidth(), h = b.getHeight();
    int[] from = degrees == 90 ? new int[] {2, 0, 3, 1} : degrees == 180 ? new int[] {3, 2, 1, 0} : degrees == 270 ? new int[] {1, 3, 0, 2} : new int[] {0, 1, 2, 3};
    for (int i = 0; i < 4; i++) {
      for (int inset = 2; inset < 100; inset += 60) {
        int got = b.getPixel(i % 2 == 0 ? inset : w - 1 - inset, i / 2 == 0 ? inset : h - 1 - inset), want = CORNERS[from[i]];
        for (int shift = 0; shift < 32; shift += 8) {
          if (Math.abs((got >>> shift & 0xff) - (want >>> shift & 0xff)) > 16) return false;
        }
      }
    }
    return true;
  }

  private void onUi(Runnable r) throws Exception {
    CountDownLatch done = new CountDownLatch(1);
    runOnUiThread(() -> {
      r.run();
      done.countDown();
    });
    if (!done.await(20, TimeUnit.SECONDS)) throw new Exception("the main thread did not answer");
  }
}
