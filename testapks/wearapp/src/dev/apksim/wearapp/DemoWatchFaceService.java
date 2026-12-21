package dev.apksim.wearapp;

import android.service.wallpaper.WallpaperService;

public class DemoWatchFaceService extends WallpaperService {
  @Override
  public Engine onCreateEngine() {
    return new Engine() {};
  }
}
