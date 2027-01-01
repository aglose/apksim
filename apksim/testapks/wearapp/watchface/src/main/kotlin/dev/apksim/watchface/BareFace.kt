package dev.apksim.watchface

import android.graphics.Color
import android.service.wallpaper.WallpaperService
import android.view.SurfaceHolder

/** A face without androidx, for which the app's control service never has an answer: blue, and it prints what it is told. */
class BareFace : WallpaperService() {
  override fun onCreateEngine(): Engine = object : Engine() {
    override fun onVisibilityChanged(visible: Boolean) = println("BareFace: visible $visible")

    override fun onSurfaceCreated(holder: SurfaceHolder) = println("BareFace: surface created")

    override fun onSurfaceDestroyed(holder: SurfaceHolder) = println("BareFace: surface destroyed")

    override fun onSurfaceRedrawNeeded(holder: SurfaceHolder) {
      val canvas = holder.lockCanvas() ?: return
      canvas.drawColor(Color.BLUE)
      holder.unlockCanvasAndPost(canvas)
    }

    override fun onDestroy() = println("BareFace: destroyed")
  }
}
