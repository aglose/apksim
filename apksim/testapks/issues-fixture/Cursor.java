package dev.apksim.issues;

import android.app.Activity;
import android.os.Bundle;
import android.os.Parcel;
import android.widget.TextView;

/** #1566. Report each independent operation even when another throws. */
public class Cursor extends Activity {
  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    Parcel p = Parcel.obtain();
    Parcel src = Parcel.obtain();
    String status = "";
    p.writeInt(7);
    src.writeInt(42);
    try {
      if (p.readInt() == 0 && p.dataPosition() == 4) status += "end ";
    } catch (RuntimeException | AssertionError e) {}
    try {
      p.setDataPosition(12);
      if (p.readInt() == 0 && p.dataPosition() == 12) status += "seek ";
    } catch (RuntimeException | AssertionError e) {}
    try {
      p.setDataPosition(0);
      if (p.readLong() == 0 && p.dataPosition() == 0) status += "short ";
    } catch (RuntimeException | AssertionError e) {}
    try {
      p.setDataPosition(0);
      p.appendFrom(src, 0, 4);
      p.setDataPosition(0);
      if (p.readInt() == 42 && p.dataSize() == 4) status += "append";
    } catch (RuntimeException | AssertionError e) {}
    p.recycle();
    src.recycle();
    TextView result = new TextView(this);
    result.setText("cursor " + status);
    setContentView(result);
  }
}
