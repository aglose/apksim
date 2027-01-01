package android.widget;

import android.content.Context;
import android.util.AttributeSet;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.LayoutInflater;
import android.view.MotionEvent;
import android.view.View;
import com.android.internal.Res;
import java.util.Locale;

/** Play, pause, skip and a seek bar over the bottom of a view, for a few seconds at a time. */
public class MediaController extends FrameLayout {
  public interface MediaPlayerControl {
    void start();
    void pause();
    int getDuration();
    int getCurrentPosition();
    void seekTo(int pos);
    boolean isPlaying();
    int getBufferPercentage();
    boolean canPause();
    boolean canSeekBackward();
    boolean canSeekForward();
    int getAudioSessionId();
  }
  private static final int SHOWN = 3000;
  private final boolean skips, own;
  private MediaPlayerControl player;
  private View anchor, root;
  private PopupWindow window;
  private boolean showing, dragging, listeners;
  private OnClickListener next, previous;
  private ImageButton pause, forward, back, nextButton, previousButton;
  private SeekBar bar;
  private TextView total, now;
  private final Runnable fade = this::hide, tick = this::tick;

  public MediaController(Context context, AttributeSet attrs) { super(context, attrs); root = this; skips = true; own = true; }
  public MediaController(Context context) { this(context, true); }
  public MediaController(Context context, boolean useFastForward) {
    super(context);
    skips = useFastForward;
    own = false;
    setFocusable(true);
    setFocusableInTouchMode(true);
    setDescendantFocusability(FOCUS_AFTER_DESCENDANTS);
    requestFocus();
  }
  @Override public void onFinishInflate() { if (own && root != null && root.findViewById(Res.id("id", "pause")) != null) wire(root); }
  public void setMediaPlayer(MediaPlayerControl p) { player = p; playing(); }
  public void setAnchorView(View v) {
    anchor = v;
    if (own) return;
    removeAllViews();
    root = LayoutInflater.from(getContext()).inflate(Res.layout("media_controller"), null);
    wire(root);
    addView(root, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));
  }
  private void wire(View v) {
    pause = Res.find(v, "pause");
    pause.requestFocus();
    pause.setOnClickListener(x -> { toggle(); show(SHOWN); });
    forward = Res.find(v, "ffwd");
    forward.setOnClickListener(x -> step(15000));
    back = Res.find(v, "rew");
    back.setOnClickListener(x -> step(-5000));
    if (!own) { forward.setVisibility(skips ? VISIBLE : GONE); back.setVisibility(skips ? VISIBLE : GONE); }
    nextButton = Res.find(v, "next");
    previousButton = Res.find(v, "prev");
    if (!own && !listeners) { nextButton.setVisibility(GONE); previousButton.setVisibility(GONE); }
    bar = Res.find(v, "mediacontroller_progress");
    bar.setMax(1000);
    bar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
      @Override public void onStartTrackingTouch(SeekBar b) { show(3600000); dragging = true; removeCallbacks(tick); }
      @Override public void onProgressChanged(SeekBar b, int at, boolean user) {
        if (!user) return;
        long to = (long) player.getDuration() * at / 1000;
        player.seekTo((int) to);
        now.setText(time((int) to));
      }
      @Override public void onStopTrackingTouch(SeekBar b) { dragging = false; progress(); playing(); show(SHOWN); post(tick); }
    });
    total = Res.find(v, "time");
    now = Res.find(v, "time_current");
    link();
  }
  private void step(int ms) { player.seekTo(player.getCurrentPosition() + ms); progress(); show(SHOWN); }
  private void toggle() { if (player.isPlaying()) player.pause(); else player.start(); playing(); }
  private void playing() {
    if (root == null || pause == null || player == null) return;
    boolean on = player.isPlaying();
    pause.setImageResource(on ? android.R.drawable.ic_media_pause : android.R.drawable.ic_media_play);
    pause.setContentDescription(getContext().getText(Res.string(on ? "lockscreen_transport_pause_description" : "lockscreen_transport_play_description")));
  }
  private static String time(int ms) {
    int s = ms / 1000;
    return s >= 3600 ? String.format(Locale.getDefault(), "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String.format(Locale.getDefault(), "%02d:%02d", s / 60, s % 60);
  }
  private int progress() {
    if (player == null || dragging) return 0;
    int at = player.getCurrentPosition(), all = player.getDuration();
    if (all > 0) bar.setProgress((int) (1000L * at / all));
    bar.setSecondaryProgress(player.getBufferPercentage() * 10);
    total.setText(time(all));
    now.setText(time(at));
    return at;
  }
  private void tick() {
    int at = progress();
    if (!dragging && showing && player.isPlaying()) postDelayed(tick, 1000 - at % 1000);
  }

  public void show() { show(SHOWN); }
  public void show(int timeout) {
    if (!showing && anchor != null) {
      progress();
      if (pause != null) pause.requestFocus();
      if (!player.canPause()) pause.setEnabled(false);
      if (!player.canSeekBackward()) back.setEnabled(false);
      if (!player.canSeekForward()) forward.setEnabled(false);
      if (!player.canSeekBackward() && !player.canSeekForward()) bar.setEnabled(false);
      if (!own) {
        measure(MeasureSpec.makeMeasureSpec(anchor.getWidth(), MeasureSpec.AT_MOST), MeasureSpec.makeMeasureSpec(anchor.getHeight(), MeasureSpec.AT_MOST));
        if (window == null) { window = new PopupWindow(this, anchor.getWidth(), LayoutParams.WRAP_CONTENT); window.setAnimationStyle(0); }
        window.setWidth(anchor.getWidth());
        int[] at = new int[2];
        anchor.getLocationOnScreen(at);
        window.showAtLocation(anchor, Gravity.NO_GRAVITY, at[0], at[1] + anchor.getHeight() - getMeasuredHeight());
      } else setVisibility(VISIBLE);
      showing = true;
    }
    playing();
    if (anchor == null) return;
    anchor.post(tick);
    anchor.removeCallbacks(fade);
    if (timeout != 0) anchor.postDelayed(fade, timeout);
  }
  public boolean isShowing() { return showing; }
  public void hide() {
    if (anchor == null || !showing) return;
    anchor.removeCallbacks(tick);
    anchor.removeCallbacks(fade);
    if (window != null) window.dismiss(); else setVisibility(GONE);
    showing = false;
  }
  @Override public boolean onTouchEvent(MotionEvent e) {
    if (e.getAction() == MotionEvent.ACTION_DOWN) show(0); else if (e.getAction() == MotionEvent.ACTION_UP) show(SHOWN); else if (e.getAction() == MotionEvent.ACTION_CANCEL) hide();
    return true;
  }
  @Override public boolean onTrackballEvent(MotionEvent e) { show(SHOWN); return false; }
  @Override public boolean dispatchKeyEvent(KeyEvent e) {
    boolean first = e.getRepeatCount() == 0 && e.getAction() == KeyEvent.ACTION_DOWN;
    switch (e.getKeyCode()) {
      case KeyEvent.KEYCODE_HEADSETHOOK: case KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE: case KeyEvent.KEYCODE_SPACE:
        if (first) { toggle(); show(SHOWN); if (pause != null) pause.requestFocus(); }
        return true;
      case KeyEvent.KEYCODE_MEDIA_PLAY: if (first && !player.isPlaying()) { player.start(); playing(); show(SHOWN); } return true;
      case KeyEvent.KEYCODE_MEDIA_STOP: case KeyEvent.KEYCODE_MEDIA_PAUSE: if (first && player.isPlaying()) { player.pause(); playing(); show(SHOWN); } return true;
      case KeyEvent.KEYCODE_VOLUME_DOWN: case KeyEvent.KEYCODE_VOLUME_UP: case KeyEvent.KEYCODE_VOLUME_MUTE: case KeyEvent.KEYCODE_CAMERA: return super.dispatchKeyEvent(e);
      case KeyEvent.KEYCODE_BACK: case KeyEvent.KEYCODE_MENU: if (first) hide(); return true;
      default: show(SHOWN); return super.dispatchKeyEvent(e);
    }
  }
  @Override public void setEnabled(boolean on) {
    if (pause != null) {
      pause.setEnabled(on);
      forward.setEnabled(on);
      back.setEnabled(on);
      nextButton.setEnabled(on && next != null);
      previousButton.setEnabled(on && previous != null);
      bar.setEnabled(on);
    }
    super.setEnabled(on);
  }
  private void link() {
    if (nextButton == null) return;
    nextButton.setOnClickListener(next);
    nextButton.setEnabled(next != null);
    previousButton.setOnClickListener(previous);
    previousButton.setEnabled(previous != null);
  }
  public void setPrevNextListeners(OnClickListener next, OnClickListener previous) {
    this.next = next;
    this.previous = previous;
    listeners = true;
    link();
    if (nextButton != null && !own) { nextButton.setVisibility(VISIBLE); previousButton.setVisibility(VISIBLE); }
  }
  @Override public CharSequence getAccessibilityClassName() { return MediaController.class.getName(); }
}
