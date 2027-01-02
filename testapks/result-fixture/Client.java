package dev.apksim.resultfixture;

import android.app.Activity;
import android.app.AlertDialog;
import android.app.Fragment;
import android.app.PendingIntent;
import android.content.Intent;
import android.content.IntentSender;
import android.os.Bundle;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.SystemClock;
import android.util.Log;
import android.view.View;

/** A running app, so the host drives its stack and delivers the child activity's result. */
public class Client extends Activity {
  private int page;
  private String state;
  private boolean waiting;
  private boolean lateDone;
  private String results;
  private boolean covered;

  private static void note(String text) {
    Log.i("ResultCheck", text);
  }

  @Override protected void onStart() {
    super.onStart();
    state = "started";
  }

  @Override protected void onStop() {
    state = "stopped";
    super.onStop();
  }

  @Override protected void onPause() {
    state = "paused";
    super.onPause();
  }

  @Override protected void onResume() {
    super.onResume();
    state = "resumed";
    note("resume " + page);
    if (lateDone && results == null) {  // two at once: the last one is on top, and both answer this one
      results = "";
      startActivityForResult(new Intent(this, Two.class).putExtra("number", 1), 1);
      startActivityForResult(new Intent(this, Two.class).putExtra("number", 2), 2);
      return;
    }
    if (lateDone) {
      if (!covered) {  // two that leave no history: the last one covers the other, which is not there after it
        covered = true;
        note("two answered" + results);
        startActivity(new Intent(this, Two.class).putExtra("number", 3).addFlags(Intent.FLAG_ACTIVITY_NO_HISTORY));
        startActivity(new Intent(this, Two.class).putExtra("number", 4).addFlags(Intent.FLAG_ACTIVITY_NO_HISTORY));
        return;
      }
      note("done");
      finish();
      return;
    }
    if (!waiting) getWindow().getDecorView().postDelayed(this::next, 750);
  }

  private void next() {
    note("focus " + page + " " + hasWindowFocus());
    if (page == 7) {  // Late: a dialog of an activity stopped under another, then the answer to this one
      waiting = true;
      page = 8;
      startActivityForResult(new Intent(this, Late.class), 108);
      return;
    }
    waiting = true;
    page = page == 5 ? 7 : page + 1;
    startActivityForResult(new Intent(this, page == 3 ? DialogPage.class : Page.class)
        .putExtra("page", page), 100 + page);
  }

  @Override protected void onActivityResult(int request, int result, Intent data) {
    super.onActivityResult(request, result, data);
    if (request == 108) {  // Late is done; this activity ends when Cover, over it, has checked its focus (onResume)
      lateDone = true;
      return;
    }
    if (results != null) {
      results += " " + request + " " + state;
      return;
    }
    waiting = false;
    boolean ok = request == 100 + page && (page == 2
        ? result == RESULT_CANCELED && data == null
        : result == RESULT_OK && data != null && !data.hasExtra("late")
            && data.getBundleExtra("nested").getInt("page") == page
            && data.getByteArrayExtra("bytes")[0] == page);
    note("result " + page + " " + state + " data=" + ok);
  }

  public static class Page extends Activity {
    private int page;

    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      page = getIntent().getIntExtra("page", 0);
      if (page == 4) answer();
      else if (page == 5) getWindow().getDecorView().postDelayed(() ->
          startActivityForResult(new Intent(this, Page.class).putExtra("page", 6), 106), 500);
      else if (page == 7) {
        getWindow().getDecorView().postDelayed(() -> {
          AlertDialog dialog = new AlertDialog.Builder(this).setTitle("Alert").setMessage("Focus").show();
          View decor = dialog.getWindow().getDecorView();
          Runnable finishWhenFocused = new Runnable() {
            @Override public void run() {
              if (decor.hasWindowFocus()) {
                note("dialogFocus true");
                answer();
              } else {
                decor.postDelayed(this, 50);
              }
            }
          };
          decor.post(finishWhenFocused);
        }, 250);
      } else getWindow().getDecorView().postDelayed(this::answer, 1000);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      super.onActivityResult(request, result, data);
      note("nested " + request + " " + (result == RESULT_OK));
      answer();
    }

    private void answer() {
      if (page == 2) {
        finish();
        return;
      }
      Bundle nested = new Bundle();
      nested.putInt("page", page);
      byte[] bytes = {(byte) page};
      Intent data = new Intent().putExtra("nested", nested).putExtra("bytes", bytes);
      setResult(RESULT_OK, data);
      finish();
      data.putExtra("late", true);
      nested.putInt("page", -1);
      bytes[0] = -1;
      if (page == 3) setResult(RESULT_CANCELED);
    }

    @Override protected void onDestroy() {
      note("destroy " + page);
      super.onDestroy();
    }
  }

  public static class DialogPage extends Page {}

  /** Answers once it has had the focus for a moment. */
  public static class Two extends Activity {
    @Override public void onWindowFocusChanged(boolean focus) {
      super.onWindowFocusChanged(focus);
      if (focus && !getIntent().hasExtra("stay")) getWindow().getDecorView().postDelayed(() -> {
        if (!hasWindowFocus() || isFinishing()) return;
        java.util.List<String> items = getIntent().getStringArrayListExtra("items");
        note((this instanceof Twin ? "twin" : "in front") + " " + getIntent().getIntExtra("number", 0) + (items == null ? "" : " " + items));
        setResult(RESULT_OK);
        finish();
      }, 500);
    }
  }

  /**
   * Stopped under {@link Cover}, it posts a dialog 500 ms after its onStop, as a late callback does, and the dialog is
   * made and shown on a thread of its own (its own looper), which then holds for 300 ms. Nothing hides it here: apksim
   * hides a stopped activity's late window, and Cover, which had the focus before the dialog came, must have it back.
   */
  public static class Late extends Activity {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      if (saved == null) startActivityForResult(new Intent(this, Cover.class), 109);
    }

    @Override protected void onStop() {
      super.onStop();
      getWindow().getDecorView().postDelayed(() -> {
        HandlerThread thread = new HandlerThread("late-dialog");
        thread.start();
        new Handler(thread.getLooper()).post(() -> {
          new AlertDialog.Builder(this).setTitle("Late").setMessage("Posted after stop").show();
          SystemClock.sleep(300);
        });
      }, 500);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      super.onActivityResult(request, result, data);
      setResult(RESULT_OK);
      finish();
    }
  }

  /** Started again with a result waiting for it, then two starts of which nothing takes the second, then startActivities. */
  public static class Again extends Activity {
    private int step;
    private String state;

    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      startActivityForResult(new Intent(this, HandOff.class), 41);
    }

    @Override protected void onStart() {
      super.onStart();
      state = "started";
    }

    @Override protected void onStop() {
      state = "stopped";
      super.onStop();
    }

    @Override protected void onNewIntent(Intent intent) {
      note("again new intent");
      step = 1;
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      note("again result " + request + (step == 0 ? "" : " " + state) + " " + result);
    }

    @Override protected void onResume() {
      super.onResume();
      if (step == 1) {
        Intent five = new Intent(this, Two.class).putExtra("number", 5);
        startActivityForResult(five, 42);
        five.setAction("used");  // which is no business of the start's any more
        startActivityForResult(new Intent("dev.apksim.resultfixture.NOTHING"), 43);
      } else if (step == 2) {
        startActivities(new Intent[] {
            new Intent(this, Two.class).putExtra("number", 6), new Intent(this, Two.class).putExtra("number", 7)});
      } else if (step == 3) {
        startActivity(new Intent(this, HandOff.class).putExtra("leaves", true).addFlags(Intent.FLAG_ACTIVITY_NO_HISTORY));
      } else if (step == 4) {
        note("done");
        finish();
      }
      if (step > 0) step++;  // 0 until it is started again
    }
  }

  /** Has its result set, and is gone, as the one it starts goes back to who asked for it. */
  public static class HandOff extends Activity {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      if (getIntent().hasExtra("gone")) {
        finish();
        return;
      }
      if (getIntent().hasExtra("leaves")) {  // covered by the second, though the first, of no history too, is between them
        startActivity(new Intent(this, HandOff.class).putExtra("gone", true).addFlags(Intent.FLAG_ACTIVITY_NO_HISTORY));
        startActivity(new Intent(this, Two.class).putExtra("number", 8));
        return;
      }
      if (getIntent().hasExtra("glass")) {  // of no history all three: the last one covers this one and the see-through one
        startActivity(new Intent(this, Glass.class).addFlags(Intent.FLAG_ACTIVITY_NO_HISTORY));
        startActivity(new Intent(this, Two.class).putExtra("number", 27).addFlags(Intent.FLAG_ACTIVITY_NO_HISTORY));
        return;
      }
      if (getIntent().hasExtra("back")) {
        getWindow().getDecorView().postDelayed(() -> startActivity(new Intent(this, Again.class)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP)), 500);
        return;
      }
      setResult(RESULT_OK);
      Intent back = new Intent(this, HandOff.class).putExtra("back", true);
      startActivity(back);
      back.setAction("used");
      finish();
    }

    @Override protected void onRestart() {
      super.onRestart();
      note("hand-off is back");
      finish();
    }
  }

  public static class Twin extends Two {}

  /** See-through, and stays. */
  public static class Glass extends Activity {}

  /** Uses each intent again right after a start: what was asked for is what it was then. */
  @SuppressWarnings("deprecation")
  public static class Same extends Activity {
    private int step;

    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      getFragmentManager().beginTransaction().add(new Asking(), "asking").commit();
      getFragmentManager().executePendingTransactions();
    }

    @Override protected void onResume() {
      super.onResume();
      java.util.ArrayList<String> items = new java.util.ArrayList<>(java.util.Arrays.asList("a", "b"));
      Intent i = new Intent(this, Two.class);
      switch (step++) {
        case 0:  // one intent for two starts, with a list that is used again too
          startActivity(i.putExtra("number", 21).putExtra("items", items));
          items.clear();
          startActivity(i.setClass(this, Twin.class).putExtra("number", 22));
          break;
        case 1:
          startActivityForResult(i.putExtra("number", 23), 51);
          i.setClass(this, Twin.class).putExtra("number", 0);
          break;
        case 2:
          getFragmentManager().findFragmentByTag("asking").startActivityForResult(i.putExtra("number", 24), 52);
          i.setClass(this, Twin.class).putExtra("number", 0);
          break;
        case 3:
          getApplicationContext().startActivity(i.putExtra("number", 25).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
          i.setClass(this, Twin.class).putExtra("number", 0);
          break;
        case 4:
          startActivities(new Intent[] {i.putExtra("number", 26)});
          i.setClass(this, Twin.class).putExtra("number", 0);
          break;
        case 5:
          startActivity(new Intent(this, HandOff.class).putExtra("glass", true).addFlags(Intent.FLAG_ACTIVITY_NO_HISTORY));
          break;
        default:
          note("done");
          finish();
      }
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      super.onActivityResult(request, result, data);
      if (request < 100) note("same result " + request + " " + result);  // a fragment's has its number in the upper bits
    }

    public static class Asking extends Fragment {
      @Override public void onActivityResult(int request, int result, Intent data) {
        note("same fragment result " + request + " " + result);
      }
    }
  }

  /** Has an answer waiting under {@link Two} when another app's comes (62 is that one). */
  public static class Peered extends Activity {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      startActivityForResult(new Intent().setClassName("dev.apksim.processes", "dev.apksim.processes.Deep"), 62);
      startActivityForResult(new Intent(this, Page.class).putExtra("page", 4), 61);
      startActivity(new Intent(this, Two.class).putExtra("stay", true));
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      note("peered result " + request);
    }
  }

  /** The ways to end more than oneself, or another. The last one is for all that there is. */
  public static class Ends extends Activity {
    private int step;

    @Override protected void onResume() {
      super.onResume();
      switch (step++) {
        case 0:  // it has an affinity of its own, so it is left
          startActivityForResult(new Intent(this, Ending.class).putExtra("name", "lower"), 71);
          break;
        case 1:
          startActivityForResult(new Intent(this, Ending.class).putExtra("name", "sub"), 72);
          later(() -> finishActivity(72));
          break;
        case 2:
          startActivityForResult(new Intent(this, Ending.class).putExtra("name", "remove"), 73);
          break;
        default:  // the root, from under another
          startActivityForResult(new Intent(this, Ending.class).putExtra("name", "over"), 74);
          later(this::finishAndRemoveTask);
      }
    }

    private void later(Runnable r) {
      new Handler(getMainLooper()).postDelayed(r, 1000);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      note("ends result " + request + " " + result);
    }

    @Override protected void onDestroy() {
      note("ends gone");
      super.onDestroy();
    }
  }

  public static class Ending extends Activity {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      String name = name();
      if (!name.equals("upper")) setResult(RESULT_OK);
      if (name.equals("lower")) startActivityForResult(new Intent(this, Ending.class).putExtra("name", "upper"), 75);
      else if (name.equals("upper")) getWindow().getDecorView().postDelayed(this::finishAffinity, 1000);
      else if (name.equals("remove")) getWindow().getDecorView().postDelayed(this::finishAndRemoveTask, 1000);
    }

    private String name() {
      return getIntent().getStringExtra("name");
    }

    @Override protected void onResume() {
      super.onResume();
      note("ending resumed " + name());
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      note("ending result " + request + " " + result);  // never: it ends with who would answer
    }
  }

  /** {@link Late} by itself, which says that it has its answer. */
  public static class Alone extends Late {
    @Override protected void onActivityResult(int request, int result, Intent data) {
      note("alone answered " + request);
      super.onActivityResult(request, result, data);
    }
  }

  /**
   * A fragment's start for a result, asked for right after one of {@link Between}, which starts the same page for itself.
   * Then a thread starts this one again and again: each comes in its turn.
   */
  @SuppressWarnings("deprecation")
  public static class Mixed extends Activity {
    private static final int STARTS = 1000;
    private int last, late;

    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      Asking fragment = new Asking();
      getFragmentManager().beginTransaction().add(fragment, "asking").commit();
      getFragmentManager().executePendingTransactions();
      startActivity(new Intent(this, Between.class));
      fragment.startActivityForResult(new Intent(this, Page.class).putExtra("page", 4), 31);
    }

    void answered(String who, int request) {
      note("mixed " + who + " " + request);
      new Thread(() -> {
        for (int i = 1; i <= STARTS; i++) {
          startActivity(new Intent(this, Mixed.class).putExtra("number", i).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP));
        }
      }).start();
    }

    @Override protected void onNewIntent(Intent intent) {
      int number = intent.getIntExtra("number", 0);
      if (number != last + 1) late++;
      last = number;
      if (number == STARTS) note("mixed out of turn " + late);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      super.onActivityResult(request, result, data);
      if (request == 31) answered("activity", request);
    }

    public static class Asking extends Fragment {
      @Override public void onActivityResult(int request, int result, Intent data) {
        ((Mixed) getActivity()).answered("fragment", request);
      }
    }
  }

  public static class Between extends Activity {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      startActivityForResult(new Intent(this, Page.class).putExtra("page", 4), 32);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      super.onActivityResult(request, result, data);
      finish();
    }
  }

  /** Starts activities that are not the app's, in each way there is, and notes the results (scripts/service-plugin-check.sh). */
  @SuppressWarnings("deprecation")
  public static class Outside extends Activity {
    /** What came back, for the test run. */
    public static final java.util.List<String> RESULTS = new java.util.concurrent.CopyOnWriteArrayList<>();
    private static final String SCREEN = "check.SCREEN";

    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      Asking fragment = new Asking();
      getFragmentManager().beginTransaction().add(fragment, "asking").commit();
      getFragmentManager().executePendingTransactions();
      startActivityForResult(new Intent(SCREEN), 3);
      startActivityForResult(new Intent(SCREEN).putExtra("later", 0), 4);
      startActivityForResult(new Intent(SCREEN).putExtra("throw", true), 5);
      fragment.startActivityForResult(new Intent(SCREEN), 6);
      try {
        startIntentSenderForResult(sender(7), 7, null, 0, 0, 0);
        startIntentSenderForResult(sender(8), 8, new Intent().putExtra("row", 8), 0, 0, 0);
        startActivity(new Intent(SCREEN));
        startActivity(new Intent(android.provider.Settings.ACTION_WIFI_SETTINGS));  // which nobody else here has
        PendingIntent.getActivity(this, 9, new Intent(SCREEN).setPackage("check.screens"), PendingIntent.FLAG_IMMUTABLE).send();
      } catch (IntentSender.SendIntentException | PendingIntent.CanceledException e) {
        throw new IllegalStateException(e);
      }
      startActivityForResult(new Intent(SCREEN).putExtra("never", true), 10);
      startActivityForResult(new Intent(SCREEN).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), 19);  // cancelled, as a new task answers nobody
      startActivityForResult(new Intent(SCREEN).putExtra("ticket", new Ticket("there")), 14);
      requestPermissions(new String[] {android.Manifest.permission.CAMERA}, 13);  // an activity start too, but not another app's
      // The app's own, though a plugin's matcher would take it.
      startActivityForResult(new Intent(SCREEN).setClass(this, Page.class).putExtra("page", 4), 11);
    }

    private IntentSender sender(int code) {
      return PendingIntent.getActivity(this, code, new Intent(SCREEN).setPackage("check.screens"), PendingIntent.FLAG_MUTABLE).getIntentSender();
    }

    static void add(String who, int request, int result, Intent data) {
      String text = who + " " + request + " " + result + " " + (data == null ? null : data.getAction());
      if (data != null && data.hasExtra("ticket")) text += " " + data.getParcelableExtra("ticket", Ticket.class).text;
      RESULTS.add(text);
      note("outside " + text);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      super.onActivityResult(request, result, data);
      add("activity", request, result, data);
      if (request == 11) startActivityForResult(new Intent(this, Forward.class), 16);  // a test run has no 11
      if (request == 16) startActivityForResult(new Intent(this, Forward.class).putExtra("after", true), 18);
      if (request == 18) startActivityForResult(new Intent(this, Forward.class).putExtra("task", true), 21);
    }

    @Override public void onRequestPermissionsResult(int request, String[] permissions, int[] results) {
      add("permission", request, results.length == 0 ? -9 : results[0], null);
    }

    public static class Asking extends Fragment {
      @Override public void onActivityResult(int request, int result, Intent data) {
        add("fragment", request, result, data);
      }
    }
  }

  /** Hands on to another app's activity what it was started for: the answer is for who asked, though this one is gone by then. */
  public static class Forward extends Activity {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      if (getIntent().hasExtra("after")) startActivityForResult(new Intent(this, Page.class).putExtra("page", 4), 17);
      else handOn();
    }

    private void handOn() {
      startActivity(new Intent(Outside.SCREEN).putExtra("later", 500).addFlags(Intent.FLAG_ACTIVITY_FORWARD_RESULT
          | (getIntent().hasExtra("task") ? Intent.FLAG_ACTIVITY_NEW_TASK : 0)));
      finish();
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      super.onActivityResult(request, result, data);
      if (request == 17) handOn();
      else Outside.add("forward", request, result, data);  // never
    }
  }

  /** A widget whose settings hand on. */
  public static class Counter extends android.appwidget.AppWidgetProvider {}

  /** Is made anew before the answer comes: by itself with the extra "recreate", else by whoever starts it. With "sleep" its onCreate waits instead. */
  public static class Waiting extends Activity {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      if (saved != null) return;
      if (getIntent().hasExtra("sleep")) {
        startActivityForResult(new Intent(Outside.SCREEN), 15);
        try {
          Thread.sleep(200);  // in a test run the main queue goes on meanwhile
        } catch (InterruptedException e) {
          throw new IllegalStateException(e);
        }
        Outside.RESULTS.add("created");
        return;
      }
      boolean recreate = getIntent().hasExtra("recreate");
      if (recreate) recreate();  // before the plugin hears of the start
      startActivityForResult(new Intent(Outside.SCREEN).putExtra("later", recreate ? 500 : 3000), 12);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      super.onActivityResult(request, result, data);
      Outside.add("activity", request, result, data);
    }
  }

  /** The activity on top while {@link Late} posts its dialog: it logs its focus, and checks it 3 s after its start. */
  public static class Cover extends Activity {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      getWindow().getDecorView().postDelayed(() -> {
        note("cover check " + hasWindowFocus());
        setResult(RESULT_OK);
        finish();
      }, 3000);
    }

    @Override public void onWindowFocusChanged(boolean focus) {
      super.onWindowFocusChanged(focus);
      note("cover focus " + focus);
    }
  }
}
