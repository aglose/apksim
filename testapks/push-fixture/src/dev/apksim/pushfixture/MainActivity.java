package dev.apksim.pushfixture;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.util.Log;
import android.widget.TextView;

/** The app's own screen, of which there is one: a start of it while it runs is its onNewIntent. */
public class MainActivity extends Activity {
  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    TextView text = new TextView(this);
    text.setText("Push fixture");
    setContentView(text);
    Log.i("pushfixture", "main importance " + PushReceiver.importance(this));
  }

  @Override
  protected void onNewIntent(Intent intent) {
    super.onNewIntent(intent);
    Log.i("pushfixture", "main again " + intent.getStringExtra("kind"));
    if ("ask".equals(intent.getStringExtra("kind"))) startActivityForResult(new Intent(this, OpenedActivity.class).putExtra("kind", "asked"), 1);
  }

  @Override
  protected void onActivityResult(int request, int result, Intent data) {
    super.onActivityResult(request, result, data);
    Log.i("pushfixture", "main hears " + result);
  }

  @Override
  protected void onDestroy() {
    super.onDestroy();
    Log.i("pushfixture", "main ended");
  }
}
