package example.app;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

public final class Hearer extends BroadcastReceiver {
  @Override public void onReceive(Context context, Intent intent) { Main.hear("broadcast", intent.getExtras()); }
}
