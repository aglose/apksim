package dev.apksim.webview;

import android.Manifest;
import android.app.ActivityThread;
import android.content.Context;
import android.content.pm.PackageManager;
import android.webkit.ServiceWorkerClient;
import android.webkit.ServiceWorkerController;
import android.webkit.ServiceWorkerWebSettings;
import android.webkit.WebSettings;

/**
 * ServiceWorkerController.getInstance(), which was null (issue 1326). The settings are kept and start as on an API 37
 * emulator; no page's service worker goes by them yet, and the client is not asked (webview.md "Not done").
 */
final class SimServiceWorkers extends ServiceWorkerController {
  private static SimServiceWorkers instance;

  private final ServiceWorkerWebSettings settings = new Settings();

  static synchronized SimServiceWorkers get() {
    if (instance == null) instance = new SimServiceWorkers();
    return instance;
  }

  static synchronized void reset() {
    instance = null;
  }

  @Override
  public ServiceWorkerWebSettings getServiceWorkerWebSettings() {
    return settings;
  }

  @Override
  public void setServiceWorkerClient(ServiceWorkerClient client) {
    if (client != null) SimWebView.once("ServiceWorkerController's client is not asked yet");
  }

  public Object $$robo$getData() {
    return RoboData.of(this);
  }

  private static final class Settings extends ServiceWorkerWebSettings {
    private int cacheMode = WebSettings.LOAD_DEFAULT;
    private boolean content = true;
    private boolean file = true;
    private boolean block = !internet();

    private static boolean internet() {
      Context app = ActivityThread.currentApplication();
      return app == null || app.checkSelfPermission(Manifest.permission.INTERNET) == PackageManager.PERMISSION_GRANTED;
    }

    @Override public synchronized void setCacheMode(int mode) { cacheMode = mode; }
    @Override public synchronized int getCacheMode() { return cacheMode; }
    @Override public synchronized void setAllowContentAccess(boolean allow) { content = allow; }
    @Override public synchronized boolean getAllowContentAccess() { return content; }
    @Override public synchronized void setAllowFileAccess(boolean allow) { file = allow; }
    @Override public synchronized boolean getAllowFileAccess() { return file; }
    @Override public synchronized boolean getBlockNetworkLoads() { return block; }

    @Override
    public synchronized void setBlockNetworkLoads(boolean flag) {
      if (!flag && !internet()) throw new SecurityException("Permission denied - application missing INTERNET permission");
      block = flag;
    }

    public Object $$robo$getData() {
      return RoboData.of(this);
    }
  }
}
