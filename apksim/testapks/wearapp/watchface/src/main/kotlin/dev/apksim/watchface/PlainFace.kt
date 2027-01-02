package dev.apksim.watchface

import android.content.ComponentName
import android.content.Intent
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.provider.Settings
import android.view.SurfaceHolder
import androidx.wear.watchface.CanvasComplication
import androidx.wear.watchface.CanvasComplicationFactory
import androidx.wear.watchface.CanvasType
import androidx.wear.watchface.ComplicationSlot
import androidx.wear.watchface.ComplicationSlotsManager
import androidx.wear.watchface.DrawMode
import androidx.wear.watchface.RenderParameters
import androidx.wear.watchface.Renderer
import androidx.wear.watchface.TapEvent
import androidx.wear.watchface.TapType
import androidx.wear.watchface.WatchFace
import androidx.wear.watchface.WatchFaceService
import androidx.wear.watchface.WatchFaceType
import androidx.wear.watchface.WatchState
import androidx.wear.watchface.complications.ComplicationSlotBounds
import androidx.wear.watchface.complications.DefaultComplicationDataSourcePolicy
import androidx.wear.watchface.complications.SystemDataSources
import androidx.wear.watchface.complications.data.ComplicationData
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.data.LongTextComplicationData
import androidx.wear.watchface.complications.data.NoDataComplicationData
import androidx.wear.watchface.complications.data.ShortTextComplicationData
import androidx.wear.watchface.style.CurrentUserStyleRepository
import androidx.wear.watchface.style.UserStyleSchema
import androidx.wear.watchface.style.UserStyleSetting
import androidx.wear.watchface.style.UserStyleSetting.ComplicationSlotsUserStyleSetting
import androidx.wear.watchface.style.UserStyleSetting.ComplicationSlotsUserStyleSetting.ComplicationSlotOverlay
import androidx.wear.watchface.style.UserStyleSetting.ComplicationSlotsUserStyleSetting.ComplicationSlotsOption
import androidx.wear.watchface.style.UserStyleSetting.ListUserStyleSetting
import androidx.wear.watchface.style.WatchFaceLayer
import java.time.Instant
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * The time in the colour of the style, on that colour's dark shade: grey on black while ambient. A tap that is not on a complication turns
 * the bar at the top on and off, and says that ClockComplication has news. The bar is blue once the face has been told that it is hidden, and white, tapped or not, while ambient on a
 * display that asks for burn-in protection. The global setting plain_face_loads_ms has it take that long to load.
 */
class PlainFace : WatchFaceService() {
  private val red = option("red")
  private val green = option("green")
  private val color = ListUserStyleSetting(UserStyleSetting.Id("color"), "Color", "Of the time", null, listOf(red, green), WatchFaceLayer.ALL_WATCH_FACE_LAYERS)

  private val slots = ComplicationSlotsUserStyleSetting(
    UserStyleSetting.Id("slots"), "Slots", "Which of the two at the bottom is on", null,
    listOf(slots("unread"), slots("count", ComplicationSlotOverlay(102, false), ComplicationSlotOverlay(103, true))),
    listOf(WatchFaceLayer.COMPLICATIONS))

  private fun slots(id: String, vararg overlays: ComplicationSlotOverlay) =
    ComplicationSlotsOption(UserStyleSetting.Option.Id(id), id, id, null, overlays.toList())

  private fun option(id: String) = ListUserStyleSetting.ListOption(UserStyleSetting.Option.Id(id), id, id, null)

  override fun createUserStyleSchema() = UserStyleSchema(listOf(color, slots))

  override fun createComplicationSlotsManager(currentUserStyleRepository: CurrentUserStyleRepository): ComplicationSlotsManager {
    val factory = CanvasComplicationFactory { _, _ -> TextComplication() }
    val none = DefaultComplicationDataSourcePolicy(SystemDataSources.NO_DATA_SOURCE, ComplicationType.SHORT_TEXT)
    val unread = DefaultComplicationDataSourcePolicy(SystemDataSources.DATA_SOURCE_UNREAD_NOTIFICATION_COUNT)  // as older faces have it, with no type
    val own = DefaultComplicationDataSourcePolicy(
      ComponentName(this, CountComplication::class.java), ComplicationType.SHORT_TEXT,
      SystemDataSources.NO_DATA_SOURCE, ComplicationType.SHORT_TEXT)
    return ComplicationSlotsManager(listOf(
      ComplicationSlot.createRoundRectComplicationSlotBuilder(100, factory, listOf(ComplicationType.SHORT_TEXT), own,
        ComplicationSlotBounds(RectF(0.2f, 0.65f, 0.45f, 0.85f))).build(),
      ComplicationSlot.createRoundRectComplicationSlotBuilder(101, factory, listOf(ComplicationType.LONG_TEXT, ComplicationType.SHORT_TEXT),
        none, ComplicationSlotBounds(RectF(0.55f, 0.65f, 0.8f, 0.85f))).build(),
      ComplicationSlot.createRoundRectComplicationSlotBuilder(102, factory, listOf(ComplicationType.SHORT_TEXT), unread,
        ComplicationSlotBounds(RectF(0.4f, 0.87f, 0.6f, 0.97f))).build(),
      ComplicationSlot.createRoundRectComplicationSlotBuilder(103, factory, listOf(ComplicationType.SHORT_TEXT), own,
        ComplicationSlotBounds(RectF(0.4f, 0.87f, 0.6f, 0.97f))).setEnabled(false).build(),
    ), currentUserStyleRepository)
  }

  override suspend fun createWatchFace(
    surfaceHolder: SurfaceHolder,
    watchState: WatchState,
    complicationSlotsManager: ComplicationSlotsManager,
    currentUserStyleRepository: CurrentUserStyleRepository,
  ): WatchFace {
    delay(Settings.Global.getInt(contentResolver, "plain_face_loads_ms", 0).toLong())
    val renderer = PlainRenderer(surfaceHolder, watchState, complicationSlotsManager, currentUserStyleRepository)
    CoroutineScope(Dispatchers.Main.immediate).launch { watchState.isVisible.collect { if (it == false) renderer.hidden = true } }
    return WatchFace(WatchFaceType.DIGITAL, renderer).setTapListener(object : WatchFace.TapListener {
      override fun onTapEvent(tapType: Int, tapEvent: TapEvent, complicationSlot: ComplicationSlot?) {
        if (tapType != TapType.UP || complicationSlot != null) return
        renderer.bar = !renderer.bar
        renderer.invalidate()
        // As androidx's libraries up to 1.2 ask for an update, and 1.3 before Android 16.
        sendBroadcast(Intent("android.support.wearable.complications.ACTION_REQUEST_UPDATE_ALL").setPackage("com.google.android.wearable.app")
          .putExtra("android.support.wearable.complications.EXTRA_PROVIDER_COMPONENT", ComponentName(this@PlainFace, ClockComplication::class.java)))
      }
    })
  }

  private inner class PlainRenderer(
    holder: SurfaceHolder,
    private val watchState: WatchState,
    private val slots: ComplicationSlotsManager,
    private val style: CurrentUserStyleRepository,
  ) : Renderer.CanvasRenderer2<PlainRenderer.Assets>(holder, style, watchState, CanvasType.HARDWARE, 1000, false) {
    var bar = false
    var hidden = false
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER }

    inner class Assets : SharedAssets {
      override fun onDestroy() {}
    }

    override suspend fun createSharedAssets() = Assets()

    override fun render(canvas: Canvas, bounds: Rect, zonedDateTime: ZonedDateTime, sharedAssets: Assets) {
      val ambient = renderParameters.drawMode == DrawMode.AMBIENT
      val chosen = if (style.userStyle.value[color]!!.toString() == "green") Color.GREEN else Color.RED
      canvas.drawColor(if (ambient) Color.BLACK else if (chosen == Color.RED) 0xff400000.toInt() else 0xff004000.toInt())
      paint.color = if (ambient) Color.GRAY else chosen
      paint.textSize = bounds.width() / 5f
      canvas.drawText(zonedDateTime.format(DateTimeFormatter.ofPattern(if (ambient) "HH:mm" else "HH:mm:ss")), bounds.exactCenterX(), bounds.exactCenterY(), paint)
      val protect = ambient && watchState.hasBurnInProtection
      paint.color = if (protect) Color.WHITE else if (hidden && !ambient) Color.BLUE else paint.color
      if (bar || protect) canvas.drawRect(bounds.width() * .3f, bounds.height() * .15f, bounds.width() * .7f, bounds.height() * .25f, paint)
      for ((_, slot) in slots.complicationSlots) if (slot.enabled) slot.render(canvas, zonedDateTime, renderParameters)
    }

    override fun renderHighlightLayer(canvas: Canvas, bounds: Rect, zonedDateTime: ZonedDateTime, sharedAssets: Assets) {}
  }

  /** The complication's text in a white box, black: text of the library's own drawable has its size by the font. */
  private inner class TextComplication : CanvasComplication {
    private var data: ComplicationData = NoDataComplicationData()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER }

    override fun getData() = data
    override fun loadData(complicationData: ComplicationData, loadDrawablesAsynchronous: Boolean) { data = complicationData }
    override fun drawHighlight(canvas: Canvas, bounds: Rect, boundsType: Int, zonedDateTime: ZonedDateTime, color: Int) {}
    override fun onRendererCreated(renderer: Renderer) {}

    override fun render(canvas: Canvas, bounds: Rect, zonedDateTime: ZonedDateTime, renderParameters: RenderParameters, slotId: Int) {
      val d = data
      val text = when (d) {
        is ShortTextComplicationData -> d.text
        is LongTextComplicationData -> d.text
        else -> return
      }
      paint.color = Color.WHITE
      canvas.drawRect(bounds, paint)
      paint.color = Color.BLACK
      paint.textSize = bounds.height() / 4f
      canvas.drawText(text.getTextAt(resources, Instant.from(zonedDateTime)).toString(), bounds.exactCenterX(), bounds.exactCenterY(), paint)
    }
  }
}
