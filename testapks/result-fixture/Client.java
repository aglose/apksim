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
          later(() -> new Thread(() -> finishActivity(72)).start());  // from any thread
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

  /**
   * Which of several activities end, where a device has them in more than one task. Each case is a chain, every one started by
   * the one before it, and then what one of them calls: "Plain Solo:1a" is a Plain and over it a Solo, and number 1 calls
   * finishAffinity(). This activity is of a task of its own, and stays. On a device, where the others take a second or two to
   * end: am start --ei wait 2500, and --ei from 20 to go on from there.
   */
  public static class Tasks extends Activity {
    /**
     * After a name: n NEW_TASK, m MULTIPLE_TASK, d NEW_DOCUMENT, w FORWARD_RESULT, r for a result, x the one that starts it
     * has finished just before, s it and the next are started in one go (of which a device makes only the one on top), b the
     * same by the application, p by a PendingIntent, i it and the next by one, l by the one that starts it with its IntentSender,
     * j it and the next with one's, for a result, o the same as l for a result, but with a getActivities of it alone.
     */
    static final String[] CASES = {
        "Plain Plain:1a", "Plain Solo:1a", "Plain Solo:0r", "Plain Solo Plain:2a", "Plain Solo Plain:0r", "Plain Solo/r:1a",
        "Plain Plain/d:1a", "Plain Plain/d:0r", "Plain Paper:1a", "Plain Paper Plain:2a",
        "Plain Plain/nm:1a", "Plain Plain/nm:1r", "Plain Plain/nm:0r", "Plain Plain/nm Plain:1r", "Plain Plain/n:1a", "Plain Plain/n:0r",
        "Plain None None:2a", "Plain None None:0r", "Plain None/n None/n:2a", "Plain None/n Bare/n:2a", "Plain None/n Bare:2a", "Plain None/n Bare:1r",
        "Plain Other/n Other:2a", "Plain Other/n Plain:2a", "Plain Other/n Plain/n:2a", "Plain Other/n Plain/n:0r", "Plain Other/n Plain/n Other/n:3a",
        "Plain Single Plain:1r", "Plain Single Plain:2a", "Plain Single/r Plain:1r", "Plain Alike:1a", "Plain Alike Plain:0r",
        "Other Plain/r Plain:2a", "Plain Plain Plain:0f", "Plain Plain:1h", "Plain Plain:1i",
        "Plain Plain:1g", "Plain Plain Plain:1g", "Plain Plain Plain:1f", "Plain Solo Plain/r:2a", "Plain Paper/r:1a", "Plain Solo/r Other:1r",
        "Plain Paper Paper:1a", "Solo Plain:0r", "None Bare/n:0r",
        "Plain Each:1a", "Plain Each:0r", "Plain Each Plain:1r", "Plain Each Plain/n:2a",
        "Plain Plain/nm Plain/n:2a", "Plain Plain/nm Plain/n:0r", "Plain Solo/r Plain:2a", "Plain Solo/r Plain/n:2a",
        "Plain Plain Plain/x:2a", "Plain Plain/nm Plain/x:2a", "Plain Paper Plain/x:2a", "Plain Other Plain/x:2a", "Other Plain/x Plain/n:2a", "Plain Plain Plain/xr:2a",
        "Plain Paper Plain/ns Plain:3a", "Plain Paper Plain/s Plain:3a", "Plain Plain Other/ns Plain:3a", "Plain Plain/r Solo/w:2a", "Plain Plain/r Paper/w:2a", "Plain Plain Paper/w:2a", "Plain Plain:1k", "Plain Plain Plain:1k",
        "Plain Plain/p:1a", "Plain Other/p:1a", "Plain Other/p:0r", "Plain Solo Plain/p:2a", "Plain Solo Plain/p:0r", "Plain Solo Other/p:2a", "Plain Paper Plain/p:2a",
        "Plain None/p:1a", "Plain Solo None/p:2a", "Plain Alike/p:1a", "Plain Each/p:1a", "Plain Plain/nm Plain/p:2a", "Plain Other/n Plain/p:2a",
        "Plain Plain/l:1a", "Plain Other/l:1a", "Plain Other/l:0r", "Plain Solo Plain/l:2a", "Plain Solo Plain/l:0r", "Plain Other/lr:1a", "Plain Solo Plain/lr:2a", "Plain None/l:1a",
        "Plain Plain/i Plain:2a", "Plain Other/i Other:2a", "Plain Other/i Plain:2a", "Plain Plain/i Other:2a", "Plain Solo Plain/i Other:3a", "Plain Solo Plain/i Plain:3a",
        "Plain None/i None:2a", "Plain Plain/i Solo:2a", "Plain Solo/i Plain:2a",
        "Plain Plain/nb Plain:2a", "Plain Other/nb Other:2a", "Plain Other/nb Plain:2a", "Plain Plain/nb Other:2a", "Plain Solo Plain/nb Other:3a", "Plain Solo Plain/nb Plain:3a", "Plain None/nb None:2a", "Plain Solo/nb Plain:2a",
        "Plain Plain/j Plain:2a", "Plain Plain/j Plain:0r", "Plain Other/j Plain:2a", "Plain Other/j Other:2a", "Plain Other/nj Plain:2a", "Plain Plain/nj Plain:2a",
        "Plain Plain/j Other/n:2a", "Plain Plain/j Solo:2a", "Plain Solo/j Plain:2a", "Plain Paper/j Plain:2a", "Plain Single/j Plain:2a", "Plain Each/j Plain:2a",
        "Plain None/j None:2a", "Plain Solo Plain/j Plain:3a", "Plain Solo Plain/j Other:3a", "Plain Plain/nm Plain/j Plain:3a",
        "Plain Plain/o:1a", "Plain Other/o:1a", "Plain Other/no:1a", "Plain Solo/o:1a", "Plain Single/o:1a", "Plain Solo Plain/o:2a",
        "Plain Plain:1t", "Plain Plain:0q", "Plain Plain:1q", "Plain Solo Plain:2t", "Plain Solo Plain:0q", "Plain Plain Plain:2t", "Plain Plain Plain:0q"};
    static final java.util.List<Link> made = new java.util.ArrayList<>();
    static final StringBuilder heard = new StringBuilder();
    static Tasks tasks;
    static String[] chain;
    static String call;
    /** How many of the chain have been asked for. */
    static int asked;
    private final Handler main = new Handler(android.os.Looper.getMainLooper());
    private int at;
    private boolean between;

    String[] cases() {
      return CASES;
    }

    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      tasks = this;
      at = getIntent().getIntExtra("from", 0);
      main.postDelayed(this::next, 300);
    }

    private void next() {
      between = false;
      if (at == cases().length) {
        note("tasks done");
        finish();
        return;
      }
      String[] parts = cases()[at].split(":");
      chain = parts[0].split(" ");
      call = parts[1];
      made.clear();
      heard.setLength(0);
      start(this, 0);
    }

    static void start(Activity by, int i) {
      asked = i + 1;
      char how = chain[i].charAt(chain[i].length() - 1);
      if (chain[i].contains("/") && (how == 's' || how == 'b' || how == 'i' || how == 'j')) {
        asked++;
        Intent[] both = {intent(by, i), intent(by, i + 1)};
        if (how == 's') by.startActivities(both);
        else if (how == 'b') by.getApplicationContext().startActivities(both);
        else if (how == 'j') send(by, android.app.PendingIntent.getActivities(by, i, both, SENT), i);
        else send(android.app.PendingIntent.getActivities(by, i, both, SENT));
        return;
      }
      if (chain[i].endsWith("/l") || chain[i].endsWith("/lr")) {
        send(by, android.app.PendingIntent.getActivity(by, i, intent(by, i), SENT), chain[i].endsWith("r") ? i : -1);
        return;
      }
      if (chain[i].contains("/") && how == 'o') {
        send(by, android.app.PendingIntent.getActivities(by, i, new Intent[] {intent(by, i)}, SENT), i);
        return;
      }
      if (chain[i].endsWith("/p")) {
        send(android.app.PendingIntent.getActivity(by, i, intent(by, i), SENT));
        return;
      }
      Intent intent = intent(by, i);
      String[] parts = chain[i].split("/");
      if (parts.length > 1 && parts[1].contains("x")) by.finish();
      if (parts.length > 1 && parts[1].contains("r")) by.startActivityForResult(intent, i);
      else by.startActivity(intent);
    }

    private static final int SENT = android.app.PendingIntent.FLAG_CANCEL_CURRENT | android.app.PendingIntent.FLAG_IMMUTABLE;

    private static void send(Activity by, android.app.PendingIntent intent, int request) {
      try {
        by.startIntentSenderForResult(intent.getIntentSender(), request, null, 0, 0, 0);
      } catch (android.content.IntentSender.SendIntentException e) {
        throw new IllegalStateException(e);
      }
    }

    private static void send(android.app.PendingIntent intent) {
      try {
        intent.send();
      } catch (android.app.PendingIntent.CanceledException e) {
        throw new IllegalStateException(e);
      }
    }

    private static Intent intent(Activity by, int i) {
      String[] parts = chain[i].split("/");
      String flags = parts.length == 1 ? "" : parts[1];
      Intent intent = new Intent().setClassName(by, "dev.apksim.resultfixture.Client$" + parts[0]).setData(android.net.Uri.parse("case:" + i));
      if (i == 0 || flags.contains("n")) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
      if (flags.contains("m")) intent.addFlags(Intent.FLAG_ACTIVITY_MULTIPLE_TASK);
      if (flags.contains("d")) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_DOCUMENT);
      if (flags.contains("w")) intent.addFlags(Intent.FLAG_ACTIVITY_FORWARD_RESULT);
      return intent;
    }

    private static Link link(int number) {
      for (Link link : made) if (link.number == number) return link;
      return null;
    }

    /** Something has come or gone: what is left is looked at once nothing does for a while. */
    void changed() {
      main.removeCallbacksAndMessages(null);
      int wait = getIntent().getIntExtra("wait", 100);
      main.postDelayed(between ? this::next : this::settled, between ? Math.min(wait, 400) : wait);
    }

    private void settled() {
      if (at == cases().length || link(chain.length - 1) == null) return;
      if (call != null) {
        Link link = link(call.charAt(0) - '0');
        char what = call.charAt(1);
        String parent = call.substring(2);
        call = null;
        if (parent.isEmpty()) link.call(what);
        else link.up(what, parent.split("/"));
        changed();
        return;
      }
      StringBuilder left = new StringBuilder(cases()[at++] + " left");
      for (int i = 0; i <= chain.length; i++) {  // and the one that h starts
        Link link = link(i);
        if (link != null && !link.isFinishing() && !link.isDestroyed()) left.append(' ').append(i);
      }
      note(left.toString() + heard);
      between = true;
      for (Link link : made) link.finish();
      changed();
    }
  }

  /**
   * The same with navigateUpTo: "Plain Other/r:1uPlain/t" goes up from number 1 to Plain. Each has a result of its own, 10 and
   * its number, and the one that is made for the intent has the number after the last.
   */
  public static class Ways extends Tasks {
    /** After the parent: t CLEAR_TOP, s SINGLE_TOP, n NEW_TASK, m MULTIPLE_TASK, c CLEAR_TASK, o REORDER_TO_FRONT. v for u: it has finished just before. */
    static final String[] CASES = {
        "Plain Other/r:1uPlain", "Plain Other/r:1uPlain/t", "Plain Other/r:1uPlain/s", "Plain Other/r:1uPlain/ts",
        "Plain Other/r None/r:2uPlain", "Plain Other/r None/r:2uPlain/t", "Plain Other/r None/r:2uPlain/s", "Plain Other/r None/r:2uPlain/ts",
        "Plain Other/r None/r:1uPlain", "Plain Other/r None/r:1uPlain/t", "Plain Other/r None/r:1uPlain/s", "Plain Other/r None/r:1uPlain/ts",
        "Top Other/r:1uTop", "Top Other/r:1uTop/t", "Top Other/r None/r:1uTop", "Top Other/r None/r:1uTop/t",
        "Alike Other/r:1uAlike", "Alike Other/r None/r:1uAlike", "Each Other/r:1uEach", "Each Other/r None/r:1uEach",
        "Plain Other/r:1uTop", "Plain Other/r None/r:1uTop", "Plain Other/r:0uOther", "Plain Plain Other/r:2uPlain", "Plain Plain/r Plain/r:2uPlain/ts",
        "Plain Other/n None/r:2uPlain", "Plain Solo Plain:2uPlain", "Plain Solo Plain:2uPlain/ts", "Plain Solo Plain:2uSolo", "Plain Plain Other/x:2uPlain",
        "Other Plain/r None/r:2uPlain", "Other Plain/r None/r:2uPlain/ts", "Plain Other/r:1uPlain/n", "Plain Other/r:1uPlain/nt", "Plain Other/r:1uPlain/nm",
        "Plain Other/r None/r:1uPlain/nc", "Plain Other/r None/r:1uPlain/o", "Paper Other/r:1uPaper", "Solo Other/r:1uSolo", "Plain Other/r:1vPlain", "Plain Other/r None/r:2vPlain/ts",
        "Plain Other/r:1uPlain/ns", "Plain Other/r:1uPlain/nts", "Top Other/r:1uTop/n", "Alike Other/r:1uAlike/n", "Alike Other/r:1uAlike/s", "Alike Other/r:1uAlike/t", "Solo Other/r:1uSolo/n", "Each Other/r:1uEach/t",
        "Plain Other/r None/r:1uPlain/n", "Plain Other/r None/r:1uPlain/nm", "Paper Other/r None/r:1uPaper", "Solo Other/r None/r:1uSolo",
        "Plain Other/r Plain/r:1uPlain", "Plain Other/r Plain/r:1uPlain/t", "Plain Other/r Plain/r:1uPlain/s", "Plain Other/r Plain/r:1uPlain/ts",
        "Top Other/r Top/r:1uTop"};

    @Override String[] cases() {
      return CASES;
    }
  }

  public static class Link extends Activity {
    /** Its place in the chain. */
    int number;
    private boolean resumed, asksAtStop, asksAtEnd;

    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      number = Integer.parseInt(getIntent().getData().getSchemeSpecificPart());
      if (Tasks.tasks instanceof Ways) setResult(10 + number);
      Tasks.made.add(this);
      Tasks.tasks.changed();
    }

    @Override protected void onResume() {
      super.onResume();
      resumed = true;
      if (number == Tasks.asked - 1 && Tasks.asked < Tasks.chain.length) Tasks.start(this, Tasks.asked);
    }

    /**
     * a finishAffinity, r finishAndRemoveTask, f and g finish and then one of those (f the second, g the first), h a start of another
     * and finish, and finishAffinity from onStop, i the same without the start, k finish, and finishAffinity from onDestroy,
     * t finishAffinity and q finishAndRemoveTask on another thread.
     */
    void call(char what) {
      if (what == 'f' || what == 'g') finish();
      if (what == 'a' || what == 'g') finishAffinity();
      if (what == 'f' || what == 'r') finishAndRemoveTask();
      if (what == 'h') startActivity(new Intent(this, Plain.class).setData(android.net.Uri.parse("case:" + Tasks.chain.length)));
      if (what == 'h' || what == 'i') asksAtStop = true;
      if (what == 'k') asksAtEnd = true;
      if (what == 't') new Thread(this::finishAffinity).start();
      if (what == 'q') new Thread(this::finishAndRemoveTask).start();
      if (asksAtStop || asksAtEnd) finish();
    }

    void up(char what, String[] parent) {
      String flags = parent.length == 1 ? "" : parent[1];
      Intent up = new Intent().setClassName(this, "dev.apksim.resultfixture.Client$" + parent[0]).setData(android.net.Uri.parse("case:" + Tasks.chain.length));
      if (flags.contains("t")) up.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP);
      if (flags.contains("s")) up.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP);
      if (flags.contains("n")) up.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
      if (flags.contains("m")) up.addFlags(Intent.FLAG_ACTIVITY_MULTIPLE_TASK);
      if (flags.contains("c")) up.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TASK);
      if (flags.contains("o")) up.addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT);
      if (what == 'v') finish();
      Tasks.heard.append(", ").append(navigateUpTo(up));
    }

    @Override protected void onNewIntent(Intent intent) {
      super.onNewIntent(intent);
      if (Tasks.tasks instanceof Ways) Tasks.heard.append(", ").append(number).append(" new intent");
    }

    @Override protected void onPause() {
      resumed = false;
      super.onPause();
    }

    @Override protected void onStop() {
      super.onStop();
      if (asksAtStop) finishAffinity();
      asksAtStop = false;
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      Tasks.heard.append(", ").append(number).append(resumed ? " resumed" : " waiting").append(" heard ").append(result);
    }

    @Override protected void onDestroy() {
      super.onDestroy();
      if (asksAtEnd) finishAffinity();
      if (Tasks.made.contains(this)) Tasks.tasks.changed();  // not one of an earlier case: a device may take its time
    }
  }

  public static class Plain extends Link {}
  /** singleTop. */
  public static class Top extends Link {}
  /** singleInstance. */
  public static class Solo extends Link {}
  /** singleTask, with an affinity of its own. */
  public static class Single extends Link {}
  /** singleTask, with the app's affinity. */
  public static class Alike extends Link {}
  /** singleInstancePerTask, with the app's affinity. */
  public static class Each extends Link {}
  /** documentLaunchMode="always". */
  public static class Paper extends Link {}
  /** Of another affinity. */
  public static class Other extends Link {}
  /** Without an affinity, as {@link Bare}. */
  public static class None extends Link {}
  public static class Bare extends Link {}

  /** navigateUpTo in each way: a {@link Parent}, a {@link Mid} (or none) and a {@link Leaf} that goes up, all for a result. */
  public static class Ups extends Activity {
    private static final int OVER = Intent.FLAG_ACTIVITY_CLEAR_TOP, SAME = OVER | Intent.FLAG_ACTIVITY_SINGLE_TOP;
    /** The flags of the intent for the parent, and what else is special. */
    private static final Object[][] CASES = {
        {0, ""}, {SAME, ""}, {OVER, ""}, {0, "top"}, {0, "absent"}, {SAME, "direct"}, {0, "direct"}, {SAME, "covered"}, {SAME ^ OVER, ""}, {0, "task"}, {SAME, "alias"}, {SAME, "named"}, {SAME, "start"}, {OVER, "start"}};
    private int step;

    @Override protected void onResume() {
      super.onResume();
      if (step == CASES.length) {
        note("done");
        finish();
        return;
      }
      Object[] it = CASES[step++];
      note("-- " + Integer.toHexString((int) it[0]) + " " + it[1]);
      String how = (String) it[1];
      Intent first = new Intent(this, how.equals("top") ? TopParent.class : how.equals("task") ? TaskParent.class : Parent.class);
      if (how.equals("alias") || how.equals("named")) first.setClassName(this, "dev.apksim.resultfixture.ParentAlias");
      startActivityForResult(first.putExtra("flags", (int) it[0]).putExtra("how", how), step);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      note("result " + request + " " + result);
    }
  }

  /** What calls an activity may have kept it from before it was made again: a {@link Turn} for each call, for a result. */
  public static class Turned extends Activity {
    private static final String[] CALLS = {"finish", "task", "affinity", "up", "back", "start", "child", "end"};
    private int step;

    @Override protected void onResume() {
      super.onResume();
      if (step == CALLS.length) {
        note("done");
        finish();
        return;
      }
      String how = CALLS[step++];
      note("-- " + how);
      startActivityForResult(new Intent(this, Turn.class).putExtra("how", how), step);
    }

    @Override protected void onNewIntent(Intent intent) {
      note("new intent");
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      note("result " + request + " " + result + (data == null ? "" : " " + data.getAction()));
    }
  }

  /** It is made again, and then the old one is called. */
  public static class Turn extends Step {
    private static Turn old;

    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      say(saved == null ? "made" : "made again");
      if (saved == null) old = this;
      getWindow().getDecorView().postDelayed(saved == null ? this::recreate : this::callsOld, 300);
    }

    private void callsOld() {
      if (!how().equals("affinity")) {
        setResult(7);
        old.setResult(RESULT_OK, new Intent("old"));
      }
      switch (how()) {
        case "finish": old.finish(); break;
        case "task": old.finishAndRemoveTask(); break;
        case "affinity": old.finishAffinity(); break;
        case "up": say("up " + old.navigateUpTo(new Intent(this, Turned.class).addFlags(Ups.SAME))); break;
        case "back": old.onBackPressed(); break;
        case "start": old.startActivityForResult(new Intent(this, Quick.class), 91); break;
        case "child":
          startActivityForResult(new Intent(this, Still.class), 92);
          new Handler().postDelayed(() -> old.finishActivity(92), 700);
          break;
        default:
      }
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      super.onActivityResult(request, result, data);
      say(this == old ? "is the old one" : "is the new one");
      finish();
    }

    @Override protected void onDestroy() {
      super.onDestroy();
      if (this == old && how().equals("end")) finish();
    }
  }

  public static class Still extends Activity {}

  /** Starts the IntentSender of a PendingIntent for a result, of one activity or of two in one go, in each way. */
  public static class Sent extends Activity {
    /** "one of several" is a getActivities with a single intent. */
    private static final String[] WAYS = {"one", "one of several", "two", "one, filled in", "one of several, filled in", "two, filled in", "two, fixed and filled in",
        "two, new task", "one of several, once", "two, once", "two, cancelled", "two, no result"};
    static final java.util.TreeSet<String> went = new java.util.TreeSet<>();
    static final StringBuilder heard = new StringBuilder();
    private final Handler main = new Handler();
    private final Runnable next = this::next;
    private int step = -1;

    @Override protected void onResume() {
      super.onResume();
      main.postDelayed(next, 500);
    }

    @Override protected void onPause() {
      super.onPause();
      main.removeCallbacks(next);
    }

    private void next() {
      if (step >= 0) note(WAYS[step] + ": went " + went + heard);
      went.clear();
      heard.setLength(0);
      if (++step == WAYS.length) {
        note("sent done");
        finish();
        return;
      }
      main.postDelayed(next, 1000);  // unless something comes up
      send(WAYS[step]);
    }

    private void send(String way) {
      Intent[] all = new Intent[way.startsWith("two") ? 2 : 1];
      for (int i = 0; i < all.length; i++) all[i] = new Intent(this, Went.class).setData(android.net.Uri.parse("went:" + (i + 1)));
      if (way.contains("new task")) all[0].addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
      int flags = PendingIntent.FLAG_CANCEL_CURRENT | (way.contains("fixed") ? PendingIntent.FLAG_IMMUTABLE : PendingIntent.FLAG_MUTABLE)
          | (way.contains("once") ? PendingIntent.FLAG_ONE_SHOT : 0);
      PendingIntent sent = way.matches("one(,.*)?") ? PendingIntent.getActivity(this, 1, all[0], flags) : PendingIntent.getActivities(this, 2, all, flags);
      if (way.contains("cancelled")) sent.cancel();
      Intent fill = way.contains("filled in") ? new Intent().putExtra("filled", true) : null;
      int request = way.contains("no result") ? -1 : 5;
      try {
        for (int i = way.contains("once") ? 2 : 1; i > 0; i--) {
          startIntentSenderForResult(sent.getIntentSender(), request, fill, 0, 0, 0);
        }
      } catch (IntentSender.SendIntentException e) {
        heard.append(", refused");
      }
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      super.onActivityResult(request, result, data);
      heard.append(", heard ").append(request).append(' ').append(result);
    }
  }

  /** Ends as it comes up, with a result of its own: 10 and its number. */
  public static class Went extends Activity {
    @Override protected void onResume() {
      super.onResume();
      String number = getIntent().getData().getSchemeSpecificPart();
      Sent.went.add(number + (getIntent().hasExtra("filled") ? " filled" : ""));
      setResult(10 + Integer.parseInt(number));
      finish();
    }
  }

  public static class Quick extends Activity {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      setResult(RESULT_OK);
      finish();
    }
  }

  /** Says what it hears. */
  public static class Step extends Activity {
    void say(String what) {
      note(getClass().getSimpleName() + " " + what);
    }

    String how() {
      return getIntent().getStringExtra("how");
    }

    void next(Class<?> c, int request) {
      startActivityForResult(new Intent(this, c).putExtras(getIntent()), request);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      say("result " + request + " " + result + (data == null ? "" : " " + data.getAction()));
    }
  }

  public static class Parent extends Step {
    private boolean left, leaving;

    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      say(how() == null ? "made again" : "made");
      setResult(RESULT_OK, new Intent("parent"));  // not sent when another is made in its place
      if (how() != null) next(how().equals("direct") ? Leaf.class : Mid.class, 81);
    }

    @Override protected void onNewIntent(Intent intent) {
      say("new intent");
    }

    /** Once it is back, it ends. The first time it only comes up on the way to the next. */
    @Override protected void onResume() {
      super.onResume();
      if (how() != null && !left) {
        left = true;
        return;
      }
      say("is back");
      if (leaving) return;
      leaving = true;
      getWindow().getDecorView().postDelayed(() -> {
        setResult(RESULT_OK);
        finish();
      }, 700);
    }
  }

  public static class TopParent extends Parent {}

  public static class TaskParent extends Parent {}

  public static class Mid extends Step {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      setResult(RESULT_OK, new Intent("mid"));
      next(Leaf.class, 82);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      super.onActivityResult(request, result, data);
      finish();
    }
  }

  public static class Leaf extends Step {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      setResult(RESULT_OK, new Intent("leaf"));
      if (how().equals("covered")) startActivity(new Intent(this, Two.class).putExtra("number", 9));
      new Handler(getMainLooper()).postDelayed(() -> {
        Class<?> to = how().equals("absent") ? Again.class : how().equals("top") ? TopParent.class : how().equals("task") ? TaskParent.class : Parent.class;
        Intent up = new Intent(this, to).addFlags(getIntent().getIntExtra("flags", 0));
        if (how().equals("named")) up.setClassName(this, "dev.apksim.resultfixture.ParentAlias");
        if (how().equals("start")) startActivity(up);  // the same way, by its flags
        else say("up " + navigateUpTo(up));
      }, how().equals("covered") ? 300 : 700);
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
