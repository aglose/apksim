package dev.apksim.watchface

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.util.Xml
import android.view.SurfaceHolder
import androidx.wear.watchface.CanvasType
import androidx.wear.watchface.ComplicationSlotsManager
import androidx.wear.watchface.DrawMode
import androidx.wear.watchface.Renderer
import androidx.wear.watchface.WatchFace
import androidx.wear.watchface.WatchFaceRuntimeService
import androidx.wear.watchface.WatchFaceType
import androidx.wear.watchface.WatchState
import androidx.wear.watchface.style.CurrentUserStyleRepository
import androidx.wear.watchface.style.UserStyleFlavors
import androidx.wear.watchface.style.UserStyleSchema
import java.time.ZonedDateTime
import org.xmlpull.v1.XmlPullParser

/**
 * Draws the face of another package, which has no code, as a watch's runtime for the Watch Face Format does: that one is on
 * watches only. Of the format it knows the Scene's background, and it draws a bar in the package's colour `bar`.
 */
class FormatFace : WatchFaceRuntimeService() {
  override fun createUserStyleSchema(resourceOnlyWatchFacePackageName: String) = UserStyleSchema(emptyList())

  override fun createComplicationSlotsManager(currentUserStyleRepository: CurrentUserStyleRepository, resourceOnlyWatchFacePackageName: String) =
    ComplicationSlotsManager(emptyList(), currentUserStyleRepository)

  override fun createUserStyleFlavors(
    currentUserStyleRepository: CurrentUserStyleRepository,
    complicationSlotsManager: ComplicationSlotsManager,
    resourceOnlyWatchFacePackageName: String,
  ) = UserStyleFlavors()

  override suspend fun createWatchFace(
    surfaceHolder: SurfaceHolder,
    watchState: WatchState,
    complicationSlotsManager: ComplicationSlotsManager,
    currentUserStyleRepository: CurrentUserStyleRepository,
    resourceOnlyWatchFacePackageName: String,
  ): WatchFace {
    val face = createPackageContext(resourceOnlyWatchFacePackageName, 0).resources
    fun id(type: String, name: String) = face.getIdentifier(name, type, resourceOnlyWatchFacePackageName)
    val background = face.openRawResource(id("raw", "watchface")).use { xml ->
      val parser = Xml.newPullParser().apply { setInput(xml, null) }
      while (parser.next() != XmlPullParser.START_TAG || parser.name != "Scene") Unit
      Color.parseColor(parser.getAttributeValue(null, "backgroundColor"))
    }
    // The same resources by the other way to them.
    val bar = packageManager.getResourcesForApplication(resourceOnlyWatchFacePackageName).getColor(id("color", "bar"), null)
    return WatchFace(WatchFaceType.DIGITAL, FormatRenderer(surfaceHolder, watchState, currentUserStyleRepository, background, bar))
  }

  private class FormatRenderer(
    holder: SurfaceHolder,
    watchState: WatchState,
    style: CurrentUserStyleRepository,
    private val background: Int,
    bar: Int,
  ) : Renderer.CanvasRenderer2<FormatRenderer.Assets>(holder, style, watchState, CanvasType.HARDWARE, 1000, false) {
    private val paint = Paint().apply { color = bar }

    class Assets : SharedAssets {
      override fun onDestroy() {}
    }

    override suspend fun createSharedAssets() = Assets()

    override fun render(canvas: Canvas, bounds: Rect, zonedDateTime: ZonedDateTime, sharedAssets: Assets) {
      canvas.drawColor(if (renderParameters.drawMode == DrawMode.AMBIENT) Color.BLACK else background)
      canvas.drawRect(bounds.width() * .3f, bounds.height() * .15f, bounds.width() * .7f, bounds.height() * .25f, paint)
    }

    override fun renderHighlightLayer(canvas: Canvas, bounds: Rect, zonedDateTime: ZonedDateTime, sharedAssets: Assets) {}
  }
}
