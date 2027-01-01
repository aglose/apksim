package android.widget;

import android.app.AlertDialog;
import android.content.Context;
import android.media.AudioAttributes;
import android.media.AudioManager;
import android.media.MediaFormat;
import android.media.MediaPlayer;
import android.net.Uri;
import android.util.AttributeSet;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import java.io.IOException;
import java.io.InputStream;
import java.util.Map;

/** A video in a surface, played by a MediaPlayer over local containers. */
public class VideoView extends SurfaceView implements MediaController.MediaPlayerControl {
  private static final int ERROR = -1, IDLE = 0, PREPARING = 1, PREPARED = 2, PLAYING = 3, PAUSED = 4, DONE = 5;
  private Uri uri;
  private Map<String, String> headers;
  private MediaPlayer player;
  private MediaController controls;
  private SurfaceHolder holder;
  private int state, target, width, height, seek, percent, session, focus = AudioManager.AUDIOFOCUS_GAIN;
  private AudioAttributes attributes;
  private MediaPlayer.OnCompletionListener onCompletion;
  private MediaPlayer.OnPreparedListener onPrepared;
  private MediaPlayer.OnErrorListener onError;
  private MediaPlayer.OnInfoListener onInfo;

  public VideoView(Context context) { this(context, null); }
  public VideoView(Context context, AttributeSet attrs) { this(context, attrs, 0); }
  public VideoView(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public VideoView(Context context, AttributeSet attrs, int style, int res) {
    super(context, attrs, style, res);
    getHolder().addCallback(new SurfaceHolder.Callback() {
      @Override public void surfaceCreated(SurfaceHolder h) { holder = h; open(); }
      @Override public void surfaceChanged(SurfaceHolder h, int format, int w, int height) { if (player != null && target == PLAYING && (VideoView.this.width == w || ready())) { if (seek != 0) seekTo(seek); start(); } }
      @Override public void surfaceDestroyed(SurfaceHolder h) { holder = null; if (controls != null) controls.hide(); release(true); }
    });
    setFocusable(true);
    setFocusableInTouchMode(true);
    requestFocus();
  }

  @Override protected void onMeasure(int ws, int hs) {
    int w = getDefaultSize(width, ws), h = getDefaultSize(height, hs);
    if (width > 0 && height > 0) {
      int wm = MeasureSpec.getMode(ws), wz = MeasureSpec.getSize(ws), hm = MeasureSpec.getMode(hs), hz = MeasureSpec.getSize(hs);
      if (wm == MeasureSpec.EXACTLY && hm == MeasureSpec.EXACTLY) {
        w = wz;
        h = hz;
        if (width * h < w * height) w = h * width / height; else if (width * h > w * height) h = w * height / width;
      } else if (wm == MeasureSpec.EXACTLY) {
        w = wz;
        h = w * height / width;
        if (hm == MeasureSpec.AT_MOST && h > hz) h = hz;
      } else if (hm == MeasureSpec.EXACTLY) {
        h = hz;
        w = h * width / height;
        if (wm == MeasureSpec.AT_MOST && w > wz) w = wz;
      } else {
        w = width;
        h = height;
        if (hm == MeasureSpec.AT_MOST && h > hz) { h = hz; w = h * width / height; }
        if (wm == MeasureSpec.AT_MOST && w > wz) { w = wz; h = w * height / width; }
      }
    }
    setMeasuredDimension(w, h);
  }
  public int resolveAdjustedSize(int desired, int spec) { return getDefaultSize(desired, spec); }

  public void setVideoPath(String path) { setVideoURI(Uri.parse(path)); }
  public void setVideoURI(Uri uri) { setVideoURI(uri, null); }
  public void setVideoURI(Uri uri, Map<String, String> headers) {
    this.uri = uri;
    this.headers = headers;
    seek = 0;
    open();
    requestLayout();
    invalidate();
  }
  public void addSubtitleSource(InputStream in, MediaFormat format) { throw new UnsupportedOperationException("VideoView.addSubtitleSource"); }
  public void setAudioFocusRequest(int v) { focus = v; }
  public void setAudioAttributes(AudioAttributes v) { if (v == null) throw new IllegalArgumentException("Illegal null AudioAttributes"); attributes = v; }
  public void stopPlayback() { release(true); }
  public void suspend() { release(false); }
  public void resume() { open(); }

  private void open() {
    if (uri == null || holder == null) return;
    release(false);
    MediaPlayer mp = player = new MediaPlayer();
    if (session != 0) mp.setAudioSessionId(session); else session = mp.getAudioSessionId();
    mp.setOnPreparedListener(p -> {
      state = PREPARED;
      if (onPrepared != null) onPrepared.onPrepared(p);
      if (controls != null) controls.setEnabled(true);
      width = p.getVideoWidth();
      height = p.getVideoHeight();
      if (seek != 0) seekTo(seek);
      if (width != 0 && height != 0) requestLayout();
      if (target == PLAYING) { start(); if (controls != null) controls.show(); }
    });
    mp.setOnVideoSizeChangedListener((p, w, h) -> { width = w; height = h; if (w != 0 && h != 0) requestLayout(); });
    mp.setOnCompletionListener(p -> { state = target = DONE; if (controls != null) controls.hide(); if (onCompletion != null) onCompletion.onCompletion(p); });
    mp.setOnErrorListener(this::failed);
    mp.setOnInfoListener((p, what, extra) -> { if (onInfo != null) onInfo.onInfo(p, what, extra); return true; });
    mp.setOnBufferingUpdateListener((p, v) -> percent = v);
    percent = 0;
    try {
      mp.setDataSource(getContext(), uri, headers);
      mp.setDisplay(holder);
      if (attributes != null) mp.setAudioAttributes(attributes);
      mp.setScreenOnWhilePlaying(true);
      mp.prepareAsync();
      state = PREPARING;
      attach();
    } catch (IOException | IllegalArgumentException e) {
      android.util.Log.w("VideoView", "Unable to open content: " + uri, e);
      failed(mp, MediaPlayer.MEDIA_ERROR_UNKNOWN, 0);
    }
  }
  private boolean failed(MediaPlayer mp, int what, int extra) {
    android.util.Log.d("VideoView", "Error: " + what + "," + extra);
    state = target = ERROR;
    if (controls != null) controls.hide();
    if (onError != null && onError.onError(mp, what, extra)) return true;
    if (getWindowToken() == null) return true;
    new AlertDialog.Builder(getContext())
        .setMessage(what == MediaPlayer.MEDIA_ERROR_NOT_VALID_FOR_PROGRESSIVE_PLAYBACK ? android.R.string.VideoView_error_text_invalid_progressive_playback : android.R.string.VideoView_error_text_unknown)
        .setPositiveButton(android.R.string.VideoView_error_button, (d, w) -> { if (onCompletion != null) onCompletion.onCompletion(player); })
        .setCancelable(false).show();
    return true;
  }
  private void release(boolean forget) {
    if (player == null) return;
    player.reset();
    player.release();
    player = null;
    state = IDLE;
    if (forget) target = IDLE;
  }
  public void setMediaController(MediaController c) { if (controls != null) controls.hide(); controls = c; attach(); }
  private void attach() {
    if (player == null || controls == null) return;
    controls.setMediaPlayer(this);
    controls.setAnchorView(getParent() instanceof android.view.View ? (android.view.View) getParent() : this);
    controls.setEnabled(ready());
  }
  public void setOnPreparedListener(MediaPlayer.OnPreparedListener l) { onPrepared = l; }
  public void setOnCompletionListener(MediaPlayer.OnCompletionListener l) { onCompletion = l; }
  public void setOnErrorListener(MediaPlayer.OnErrorListener l) { onError = l; }
  public void setOnInfoListener(MediaPlayer.OnInfoListener l) { onInfo = l; }

  private boolean ready() { return player != null && state != ERROR && state != IDLE && state != PREPARING; }
  private void toggle() { if (controls.isShowing()) controls.hide(); else controls.show(); }
  @Override public boolean onTouchEvent(MotionEvent e) { if (e.getAction() == MotionEvent.ACTION_DOWN && ready() && controls != null) toggle(); return super.onTouchEvent(e); }
  @Override public boolean onTrackballEvent(MotionEvent e) { if (e.getAction() == MotionEvent.ACTION_DOWN && ready() && controls != null) toggle(); return super.onTrackballEvent(e); }
  @Override public boolean onKeyDown(int code, KeyEvent e) {
    if (ready() && controls != null) switch (code) {
      case KeyEvent.KEYCODE_HEADSETHOOK: case KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE:
        if (player.isPlaying()) { pause(); controls.show(); } else { start(); controls.hide(); }
        return true;
      case KeyEvent.KEYCODE_MEDIA_PLAY: if (!player.isPlaying()) { start(); controls.hide(); } return true;
      case KeyEvent.KEYCODE_MEDIA_STOP: case KeyEvent.KEYCODE_MEDIA_PAUSE: if (player.isPlaying()) { pause(); controls.show(); } return true;
      case KeyEvent.KEYCODE_BACK: case KeyEvent.KEYCODE_VOLUME_UP: case KeyEvent.KEYCODE_VOLUME_DOWN: case KeyEvent.KEYCODE_VOLUME_MUTE: case KeyEvent.KEYCODE_MENU: case KeyEvent.KEYCODE_CALL: case KeyEvent.KEYCODE_ENDCALL: break;
      default: toggle();
    }
    return super.onKeyDown(code, e);
  }
  @Override public void start() { if (ready()) { player.start(); state = PLAYING; } target = PLAYING; }
  @Override public void pause() { if (ready() && player.isPlaying()) { player.pause(); state = PAUSED; } target = PAUSED; }
  @Override public int getDuration() { return ready() ? player.getDuration() : -1; }
  @Override public int getCurrentPosition() { return ready() ? player.getCurrentPosition() : 0; }
  @Override public void seekTo(int ms) { if (ready()) { player.seekTo(ms); seek = 0; } else seek = ms; }
  @Override public boolean isPlaying() { return ready() && player.isPlaying(); }
  @Override public int getBufferPercentage() { return player != null ? percent : 0; }
  @Override public boolean canPause() { return ready(); }
  @Override public boolean canSeekBackward() { return ready(); }
  @Override public boolean canSeekForward() { return ready(); }
  @Override public int getAudioSessionId() {
    if (session == 0) { MediaPlayer p = new MediaPlayer(); session = p.getAudioSessionId(); p.release(); }
    return session;
  }
  @Override public CharSequence getAccessibilityClassName() { return VideoView.class.getName(); }
}
