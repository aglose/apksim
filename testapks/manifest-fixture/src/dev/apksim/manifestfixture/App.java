package dev.apksim.manifestfixture;

import android.app.Application;
import android.content.Context;

public class App extends Application {
  private String atAttach;

  @Override
  protected void attachBaseContext(Context base) {
    super.attachBaseContext(base);
    atAttach = Application.getProcessName() + " " + getApplicationInfo().processName;
  }

  @Override
  public void onCreate() {
    super.onCreate();
    Facts.say("process at attachBaseContext", atAttach);
    Facts.say("onCreate.providers", Facts.count("TwoNames") + " own, " + Facts.count("OtherProvider") + " of :other");
  }
}
