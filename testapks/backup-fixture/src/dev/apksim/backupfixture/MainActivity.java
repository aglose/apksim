package dev.apksim.backupfixture;

import android.app.Activity;
import android.app.LocaleConfig;
import android.database.sqlite.SQLiteDatabase;
import android.os.Build;
import android.os.Bundle;
import android.widget.TextView;

/** Has a preference and a database that stays open. */
public final class MainActivity extends Activity {
  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    getSharedPreferences("app", MODE_PRIVATE).edit().putInt("launches", 1).apply();
    SQLiteDatabase open = openOrCreateDatabase("open.db", MODE_PRIVATE, null);
    open.execSQL("CREATE TABLE IF NOT EXISTS t (n)");
    open.execSQL("INSERT INTO t VALUES (1)");
    Agent.make(new java.io.File(getFilesDir(), "rebuilt.db"), 1);
    TextView text = new TextView(this);
    if (Build.VERSION.SDK_INT >= 33) text.setText("languages " + new LocaleConfig(this).getSupportedLocales());
    setContentView(text);
  }
}
