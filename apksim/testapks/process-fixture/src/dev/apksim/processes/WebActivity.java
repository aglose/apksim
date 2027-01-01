package dev.apksim.processes;

import android.Manifest;
import android.app.Activity;
import android.app.ActivityManager;
import android.app.Dialog;
import android.content.BroadcastReceiver;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.database.Cursor;
import android.net.Uri;
import android.graphics.Rect;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.Process;
import android.os.SystemClock;
import android.provider.OpenableColumns;
import android.text.Editable;
import android.text.TextWatcher;
import android.util.Log;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.function.Consumer;

/**
 * Runs in :web, does what its intent says ("do") once it is in front and answers; without that it stays, and logs what
 * reaches it as "WEB ..." for scripts/app-processes-check.sh.
 */
public class WebActivity extends Activity {
  /** The state of the one that changed last. */
  static volatile String state = "none";
  private EditText text;
  private static int destroyed;

  private String todo;
  private boolean done;
  private int pauses;
  private int taps;
  private final int number = ++count;
  private static int count;
  private final BroadcastReceiver go = new BroadcastReceiver() {
    @Override public void onReceive(Context c, Intent i) { answer(App.getProcessName()); }
  };

  private ClipboardManager.OnPrimaryClipChangedListener listener;

  private static String copied(ClipboardManager c) {
    if (!c.hasPrimaryClip()) return "nothing copied";
    String text = c.getPrimaryClip().getItemAt(0).getText().toString();
    return "copied " + (text.length() > 100 ? text.length() + " characters" : text);
  }

  private void log(String what) {
    Log.i("Processes", "WEB " + getClass().getSimpleName() + " " + what);
  }

  /** For the order of lines of two processes, which reach the log in their own time. */
  static String now() {
    return " at " + System.currentTimeMillis();
  }

  private void state(String s) {
    state = s;
    log(s + now());
  }

  @Override
  protected void onCreate(Bundle saved) {
    if (String.valueOf(getIntent().getStringExtra("do")).startsWith("see through")) setTheme(android.R.style.Theme_Translucent_NoTitleBar);
    super.onCreate(saved);
    todo = getIntent().getStringExtra("do");
    ClipboardManager clipboard = getSystemService(ClipboardManager.class);
    log("starts with " + copied(clipboard));
    clipboard.addPrimaryClipChangedListener(listener = () -> log("hears of " + copied(clipboard)));
    if ("redirect".equals(todo)) {
      startActivity(new Intent(this, HereDialog.class).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP));
      finish();
      return;
    }
    FrameLayout all = new FrameLayout(this);
    if (todo == null || !todo.startsWith("see through")) all.setBackgroundColor(0xff3366cc);
    text = new EditText(this);
    text.setSingleLine();
    text.setId(android.R.id.edit);  // so that what is typed is kept when the activity is made again
    text.addTextChangedListener(new TextWatcher() {
      @Override public void beforeTextChanged(CharSequence s, int start, int count, int after) { }
      @Override public void onTextChanged(CharSequence s, int start, int before, int count) { }
      @Override
      public void afterTextChanged(Editable s) {
        log("text " + s);
        if (s.toString().equals("solid")) getWindow().clearFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE);
        if (s.toString().endsWith("beside")) beside();
        if (s.toString().equals("busy")) SystemClock.sleep(400);
        if (s.toString().equals("over")) {
          SystemClock.sleep(300);
          finish();
        }
        if (s.toString().equals("ask")) {
          s.clear();
          getWindow().addFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE);
          requestPermissions(new String[] {Manifest.permission.CAMERA}, 7);
        }
        if (s.toString().endsWith("stuck")) SystemClock.sleep(4000);
        if (s.toString().equals("hidden")) getWindow().getDecorView().setVisibility(View.INVISIBLE);
        if (s.toString().equals("copy")) getSystemService(ClipboardManager.class).setPrimaryClip(ClipData.newPlainText("web", "from :web " + Process.myPid()));
        if (s.toString().endsWith("large")) all.setContentDescription("x".repeat(6 << 20));  // fits in a frame
        if (s.toString().endsWith("long")) all.setContentDescription("x".repeat(9 << 20));
        if (s.toString().endsWith("much")) getSystemService(ClipboardManager.class).setPrimaryClip(ClipData.newPlainText("web", "x".repeat(9 << 20)));
        if (s.toString().endsWith("remove")) getSystemService(ActivityManager.class).getAppTasks().get(0).finishAndRemoveTask();
        if (s.toString().endsWith("affinity")) finishAffinity();
        if (s.toString().endsWith("nowhere")) android.util.Log.i("Processes", "WEB up " + navigateUpTo(new Intent(WebActivity.this, HereDialog.class)));
        if (s.toString().endsWith("stairs")) startActivity(new Intent(WebActivity.this, AnswerActivity.class).putExtra("stay", true).putExtra("over", true));
        if (s.toString().endsWith("climb")) startActivity(new Intent(WebActivity.this, AnswerActivity.class).putExtra("stay", true).putExtra("up", true));
        if (s.toString().endsWith("upwards")) android.util.Log.i("Processes", "WEB up " + navigateUpTo(new Intent(WebActivity.this, AnswerActivity.class).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)));
        if (s.toString().equals("front")) text.postDelayed(() -> getSystemService(ActivityManager.class).getAppTasks().get(0).moveToFront(), 1500);
        if (s.toString().equals("later")) text.postDelayed(() -> startActivity(new Intent(WebActivity.this, WebActivity.class)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP).putExtra("text", "back to")), 1500);
        if (s.toString().equals("again")) startActivity(new Intent(getIntent()).setFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
      }
    });
    all.addView(text, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 200, Gravity.BOTTOM));
    LinearLayout buttons = new LinearLayout(this);
    button(buttons, "More", b -> {
      if ("slow".equals(todo)) b.setText("Tapped");
      else b.postDelayed(() -> b.setText("More of " + number + (++taps > 1 ? " tapped " + taps : "")), 700);
    });
    button(buttons, "Elsewhere", b -> startActivity(new Intent(this, AnswerActivity.class).putExtra("stay", true)));
    FrameLayout.LayoutParams above = new FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, 100, Gravity.BOTTOM);
    above.bottomMargin = 220;  // the text field's 200, and a gap
    all.addView(buttons, above);
    button(buttons, "Bars", b -> {
      WindowInsetsController c = getWindow().getInsetsController();
      c.setSystemBarsAppearance(WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS, WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS);
      c.hide(WindowInsets.Type.navigationBars());
    });
    button(buttons, "Camera", b -> requestPermissions(new String[] {Manifest.permission.CAMERA}, 7));
    int fill = ViewGroup.LayoutParams.MATCH_PARENT;
    setContentView(all, this instanceof WebDialog ? new ViewGroup.LayoutParams(500, 600) : new ViewGroup.LayoutParams(fill, fill));
    text.requestFocus();
    if ("only dialog".equals(todo)) {
      View own = getWindow().getDecorView();
      own.getViewTreeObserver().addOnPreDrawListener(() -> {  // before its first frame
        own.setVisibility(View.INVISIBLE);
        return true;
      });
      View blue = new View(this);
      blue.setBackgroundColor(0xff3366cc);
      blue.setOnTouchListener((v, e) -> {
        log("dialog touch " + MotionEvent.actionToString(e.getAction()));
        return true;
      });
      Dialog d = new Dialog(this, android.R.style.Theme_Black_NoTitleBar_Fullscreen);
      d.setContentView(blue);
      d.setOnDismissListener(x -> finish());
      d.show();
    }
    if ("late".equals(todo)) {
      View own = getWindow().getDecorView();
      boolean[] now = {false};
      own.getViewTreeObserver().addOnPreDrawListener(() -> {
        if (!now[0]) own.setVisibility(View.INVISIBLE);
        return true;
      });
      own.postDelayed(() -> {
        now[0] = true;
        own.setVisibility(View.VISIBLE);
      }, 2500);
    }
    if ("beside".equals(todo)) beside();
    if ("through".equals(todo)) getWindow().addFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE);
    state("created in " + App.getProcessName());
    if (System.getProperty("apksim.snapshot") != null) log("draws for a snapshot");
    log("has noAutofill " + System.getProperty("apksim.noAutofill") + " anrTimeout " + System.getProperty("apksim.anrTimeout")
        + " navBar " + System.getProperty("apksim.navBar") + " maxFps " + System.getProperty("apksim.maxFps"));
    if (getIntent().hasExtra("list")) log("list " + getIntent().getStringArrayListExtra("list"));
    log("is " + size());
  }

  private String size() {
    Rect r = getWindowManager().getCurrentWindowMetrics().getBounds();
    return r.width() + "x" + r.height() + " turned " + getDisplay().getRotation();
  }

  @Override
  public void onRequestPermissionsResult(int request, String[] permissions, int[] results) {
    log("asked " + request + " " + permissions[0] + " " + results[0] + " " + checkSelfPermission(permissions[0]));
  }

  private void button(LinearLayout in, String text, Consumer<Button> does) {
    Button b = new Button(this);
    b.setText(text);
    b.setAllCaps(false);
    b.setOnClickListener(v -> does.accept(b));
    in.addView(b);
  }

  /** Touches beside its window go to what is below. */
  private void beside() {
    setFinishOnTouchOutside(false);
    getWindow().addFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL | WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH);
  }

  private void answer(String text) {
    setResult(RESULT_OK, new Intent().putExtra("text", text));
    finish();
  }

  @Override
  protected void onResume() {
    super.onResume();
    state("resumed");
    if (todo == null || todo.equals("slow") || todo.equals("dialog behind") || todo.equals("late") || todo.equals("through") || todo.equals("beside") || todo.startsWith("see through") || todo.equals("only dialog") || todo.equals("turn see through") || done) return;
    done = true;
    switch (todo) {
      case "answer": answer(App.getProcessName()); break;
      case "finish": finish(); break;
      case "ask here": startActivityForResult(new Intent(this, AnswerActivity.class), 9); break;
      case "ask there": startActivityForResult(new Intent(this, WebActivity.class).putExtra("do", "answer"), 9); break;
      case "single top":
        startActivity(new Intent(this, WebActivity.class).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP).putExtra("text", "again to"));
        break;
      case "clear top":
        startActivity(new Intent(this, WebDialog.class).putExtra("do", "go back"));
        break;
      case "go back":
        startActivity(new Intent(this, WebActivity.class).putExtra("text", "back to")
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP));
        break;
      case "ask behind": startActivityForResult(new Intent(this, AnswerActivity.class).putExtra("behind", true), 9); break;
      case "wait":
        registerReceiver(go, new IntentFilter("dev.apksim.processes.GO"), Context.RECEIVER_NOT_EXPORTED);
        App.ask(this, "local", "shown");
        break;
      case "answer and end in onPause": answer(App.getProcessName()); break;
      case "answer and end": answer(App.getProcessName()); Process.killProcess(Process.myPid()); break;
      case "pick": startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*"), 20); break;
      case "save": startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT).setType("text/plain").putExtra(Intent.EXTRA_TITLE, "web.txt"), 21); break;
      case "kill": Process.killProcess(Process.myPid()); break;
      default: answer("cannot " + todo);
    }
  }

  @Override
  protected void onNewIntent(Intent i) {
    super.onNewIntent(i);
    String text = i.getStringExtra("text");
    log("new intent " + text);
    if ("back to".equals(text)) {
      // The one above it is destroyed on its own time.
      getWindow().getDecorView().postDelayed(() -> answer(text + " the same, above " + (destroyed == number + 1 ? "destroyed" : "not")), 1000);
    } else {
      answer(text + " the same");
    }
  }

  @Override
  protected void onActivityResult(int request, int code, Intent data) {
    log("result " + request + " " + code);
    if (request == 20) {
      log("picked " + (data == null ? "nothing" : read(data.getData())));
      return;
    }
    if (request == 21) {
      log("saves to " + (data == null ? "nothing" : data.getData()));
      return;
    }
    if ("ask behind".equals(todo)) {
      log("has the result while " + state);
      return;
    }
    answer(request + " " + code + " " + (data == null ? "nothing" : data.getStringExtra("text")) + " paused " + pauses);
  }

  /** The name, size, type and text of the file at URI. */
  private String read(Uri uri) {
    try (Cursor c = getContentResolver().query(uri, null, null, null, null); InputStream in = getContentResolver().openInputStream(uri)) {
      c.moveToFirst();
      return c.getString(c.getColumnIndexOrThrow(OpenableColumns.DISPLAY_NAME)) + " " + c.getLong(c.getColumnIndexOrThrow(OpenableColumns.SIZE))
          + " " + getContentResolver().getType(uri) + " " + new String(in.readAllBytes(), StandardCharsets.UTF_8);
    } catch (Exception e) {
      return e.toString();
    }
  }

  @Override public void onWindowFocusChanged(boolean has) { log("focus " + has); }
  @Override protected void onUserLeaveHint() { log("leaves"); }

  @Override
  protected void onPause() {
    super.onPause();
    if ("see through, then hidden".equals(todo)) text.postDelayed(() -> getWindow().getDecorView().setVisibility(View.INVISIBLE), 700);
    if ("turn see through".equals(todo)) {
      text.postDelayed(() -> {  // as one made anew under another may be
        setTheme(android.R.style.Theme_Translucent_NoTitleBar);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE);
        text.setHint("see-through");
      }, 700);
    }
    if (text != null && text.getText().toString().startsWith("busy")) log("has as it pauses: " + text.getText() + ".");
    pauses++;
    if (isFinishing()) log("is finishing as it pauses");
    if ("dialog behind".equals(todo)) {
      text.postDelayed(() -> {
        android.app.Dialog d = new android.app.Dialog(this) {
          @Override public void onWindowFocusChanged(boolean has) { log("dialog focus " + has); }
        };
        d.setContentView(new View(this));
        d.show();
        log("dialog shown");
      }, 500);
      todo = null;
    }
    if ("slow".equals(todo)) SystemClock.sleep(200);
    if ("answer and end in onPause".equals(todo)) Process.killProcess(Process.myPid());
    state("paused");
  }

  @Override
  protected void onRestart() {
    super.onRestart();
    log("restarts");
  }

  @Override
  protected void onStop() {
    super.onStop();
    if ("slow".equals(todo)) SystemClock.sleep(100);
    state("stopped");
    log("is behind, importance " + importance());
  }

  static int importance() {
    ActivityManager.RunningAppProcessInfo me = new ActivityManager.RunningAppProcessInfo();
    ActivityManager.getMyMemoryState(me);
    return me.importance;
  }

  @Override
  protected void onDestroy() {
    super.onDestroy();
    if ("wait".equals(todo)) unregisterReceiver(go);
    destroyed = number;
    if (listener != null) getSystemService(ClipboardManager.class).removePrimaryClipChangedListener(listener);
    state("destroyed");
    new Handler(Looper.getMainLooper()).postDelayed(() -> log("is gone, importance " + importance()), 500);
  }

  @Override
  public boolean dispatchTouchEvent(MotionEvent e) {
    int action = e.getActionMasked();
    if (action != MotionEvent.ACTION_MOVE || e.getPointerCount() > 1) {
      log("touch " + MotionEvent.actionToString(action) + " " + e.getPointerCount() + " at " + (int) e.getRawX() + "," + (int) e.getRawY());
    }
    if (action == MotionEvent.ACTION_DOWN && "slow".equals(todo)) SystemClock.sleep(300);
    super.dispatchTouchEvent(e);
    return true;
  }

  @Override
  public boolean dispatchGenericMotionEvent(MotionEvent e) {
    log("wheel " + e.getAxisValue(MotionEvent.AXIS_VSCROLL));
    return super.dispatchGenericMotionEvent(e);
  }
}
