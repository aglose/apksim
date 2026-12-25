package dev.apksim.resultfixture;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.os.Bundle;
import android.util.Log;
import android.view.View;

/** A running app, so the host drives its stack and delivers the child activity's result. */
public class Client extends Activity {
  private int page;
  private String state;
  private boolean waiting;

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
    if (!waiting) getWindow().getDecorView().postDelayed(this::next, 750);
  }

  private void next() {
    note("focus " + page + " " + hasWindowFocus());
    if (page == 7) {
      note("done");
      finish();
      return;
    }
    waiting = true;
    page = page == 5 ? 7 : page + 1;
    startActivityForResult(new Intent(this, page == 3 ? DialogPage.class : Page.class)
        .putExtra("page", page), 100 + page);
  }

  @Override protected void onActivityResult(int request, int result, Intent data) {
    super.onActivityResult(request, result, data);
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
}
