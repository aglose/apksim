package dev.apksim.platformfixture;

import android.app.Activity;
import android.os.Bundle;
import android.util.Log;
import android.widget.TextView;

/** Reports what the platform answers an app. */
public class Main extends Activity {
  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    TextView text = new TextView(this);
    text.setText("Platform fixture");
    setContentView(text);
    Parcels.values();
    Parcels.binders();
    Utils.collections(); Utils.values(); Utils.json(); Utils.xml(); Utils.files(this);
    Device.configuration(this); Device.display(this);
    Notices.run(this);
    Hardware.check(this);
    Odds.check(this); Rest.check(this); More.check(this); Members.look();
    Acts.check(this);
    Texts.run(this);
    Parcels.messages(this::done);
  }


  private void done() {
    Log.i("platformfixture", "done=true");
    finish();
  }
}
