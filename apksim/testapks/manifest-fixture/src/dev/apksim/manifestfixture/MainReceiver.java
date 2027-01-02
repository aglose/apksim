package dev.apksim.manifestfixture;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

public class MainReceiver extends BroadcastReceiver {
  private final String injected;

  public MainReceiver(String injected) { this.injected = injected; }

  @Override public void onReceive(Context context, Intent intent) {
    Facts.say("receiver", injected);
    Facts.made("heard");
  }
}
