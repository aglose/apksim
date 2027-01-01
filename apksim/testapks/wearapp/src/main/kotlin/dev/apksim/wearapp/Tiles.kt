package dev.apksim.wearapp

import androidx.wear.protolayout.ActionBuilders
import androidx.wear.protolayout.ColorBuilders.argb
import androidx.wear.protolayout.DimensionBuilders.dp
import androidx.wear.protolayout.DimensionBuilders.expand
import androidx.wear.protolayout.DimensionBuilders.sp
import androidx.wear.protolayout.LayoutElementBuilders.Box
import androidx.wear.protolayout.LayoutElementBuilders.Column
import androidx.wear.protolayout.LayoutElementBuilders.FontStyle
import androidx.wear.protolayout.LayoutElementBuilders.Image
import androidx.wear.protolayout.LayoutElementBuilders.Layout
import androidx.wear.protolayout.LayoutElementBuilders.LayoutElement
import androidx.wear.protolayout.LayoutElementBuilders.Text
import androidx.wear.protolayout.ModifiersBuilders.Background
import androidx.wear.protolayout.ModifiersBuilders.Clickable
import androidx.wear.protolayout.ModifiersBuilders.Corner
import androidx.wear.protolayout.ModifiersBuilders.Modifiers
import androidx.wear.protolayout.ModifiersBuilders.Padding
import androidx.wear.protolayout.ResourceBuilders
import androidx.wear.protolayout.StateBuilders.State
import androidx.wear.protolayout.TimelineBuilders.TimeInterval
import androidx.wear.protolayout.TimelineBuilders.Timeline
import androidx.wear.protolayout.TimelineBuilders.TimelineEntry
import androidx.wear.protolayout.TypeBuilders.StringLayoutConstraint
import androidx.wear.protolayout.TypeBuilders.StringProp
import androidx.wear.protolayout.expression.AppDataKey
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicInstant
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicInt32
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicString
import androidx.wear.protolayout.expression.DynamicDataBuilders.DynamicDataValue
import androidx.wear.tiles.EventBuilders
import androidx.wear.tiles.RequestBuilders
import androidx.wear.tiles.TileBuilders.Tile
import androidx.wear.tiles.TileService
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import java.time.Instant

private val COUNT = AppDataKey<DynamicInt32>("count")

/**
 * A count kept in the tile's state: "Add" sends the next one back with a new request (a LoadAction), "Open" starts an
 * activity. The green bar is a drawable of this app, which the tile only names. The "Live" line has the count too, but reads
 * it from the tile's state as the watch draws it. The last lines have the events the
 * system UI sent, in order, and the click the request came from.
 */
class CounterTile : TileService() {
  override fun onTileRequest(request: RequestBuilders.TileRequest): ListenableFuture<Tile> {
    val count = request.currentState.keyToValueMapping[COUNT]?.intValue ?: 0
    val shown = State.Builder().addKeyToValueMapping(COUNT, DynamicDataValue.fromInt(count)).build()
    val next = State.Builder().addKeyToValueMapping(COUNT, DynamicDataValue.fromInt(count + 1)).build()
    val open = ActionBuilders.AndroidActivity.Builder().setPackageName(packageName).setClassName(ModernActivity::class.java.name)
    val shape = if (request.deviceConfiguration.screenShape == 1) "round" else "square"
    val column = Column.Builder()
      .addContent(Image.Builder().setResourceId("mark").setWidth(dp(40f)).setHeight(dp(20f)).build())
      .addContent(text("Count $count on $shape"))
      .addContent(button("Add", ActionBuilders.LoadAction.Builder().setRequestState(next).build()))
      .addContent(button("Open", ActionBuilders.LaunchAction.Builder().setAndroidActivity(open.build()).build()))
      .addContent(liveText(DynamicString.constant("Live ").concat(DynamicInt32.from(COUNT).format())))
      .addContent(text("Events $events"))
      .addContent(text("Click ${request.currentState.lastClickableId.ifEmpty { "none" }}"))
    val root = Box.Builder().setWidth(expand()).setHeight(expand()).addContent(column.build()).build()
    return Futures.immediateFuture(
      Tile.Builder().setResourcesVersion("1").setTileTimeline(Timeline.fromLayoutElement(root)).setState(shown).build())
  }

  override fun onTileResourcesRequest(request: RequestBuilders.ResourcesRequest): ListenableFuture<ResourceBuilders.Resources> {
    val mark = ResourceBuilders.ImageResource.Builder().setAndroidResourceByResId(
      ResourceBuilders.AndroidImageResourceByResId.Builder().setResourceId(R.drawable.tile_mark).build()).build()
    return Futures.immediateFuture(
      ResourceBuilders.Resources.Builder().setVersion(request.version).addIdToImageMapping("mark", mark).build())
  }

  override fun onTileAddEvent(event: EventBuilders.TileAddEvent) { events += "a" }
  @Deprecated("The library's newer callback gets these too")
  override fun onTileEnterEvent(event: EventBuilders.TileEnterEvent) { events += "e" }
  @Deprecated("The library's newer callback gets these too")
  override fun onTileLeaveEvent(event: EventBuilders.TileLeaveEvent) { events += "l" }
  override fun onTileRemoveEvent(event: EventBuilders.TileRemoveEvent) { events += "r" }

  private fun button(label: String, action: ActionBuilders.Action): LayoutElement =
    Box.Builder().addContent(text(label)).setModifiers(
      Modifiers.Builder()
        .setBackground(Background.Builder().setColor(argb(0xff154661.toInt())).setCorner(Corner.Builder().setRadius(dp(14f)).build()).build())
        .setPadding(Padding.Builder().setAll(dp(6f)).build())
        .setClickable(Clickable.Builder().setId(label).setOnClick(action).build())
        .build()).build()

  private companion object {
    /** The process's, as a service may be made again. */
    var events = ""
  }
}

/**
 * Answers once, with a timeline of two entries, "Sooner" for six seconds and then "Later", and fails after that as an
 * app with a bug does: the library logs it and the system UI hears nothing.
 */
class BrokenTile : TileService() {
  override fun onTileRequest(request: RequestBuilders.TileRequest): ListenableFuture<Tile> {
    if (answered) return Futures.immediateFailedFuture(IllegalStateException("no tile today"))
    answered = true
    val soon = TimeInterval.Builder().setStartMillis(0).setEndMillis(System.currentTimeMillis() + 6000).build()
    val timeline = Timeline.Builder()
      .addTimelineEntry(TimelineEntry.Builder().setLayout(Layout.fromLayoutElement(text("Later"))).build())
      .addTimelineEntry(TimelineEntry.Builder().setLayout(Layout.fromLayoutElement(text("Sooner"))).setValidity(soon).build())
    return Futures.immediateFuture(Tile.Builder().setResourcesVersion("1").setTileTimeline(timeline.build()).build())
  }

  override fun onTileResourcesRequest(request: RequestBuilders.ResourcesRequest) = noResources(request)

  private companion object {
    var answered = false
  }
}

/** The seconds since it was asked for, counted by the watch: the app answers once. */
class ClockTile : TileService() {
  override fun onTileRequest(request: RequestBuilders.TileRequest): ListenableFuture<Tile> {
    val since = DynamicInstant.withSecondsPrecision(Instant.now()).durationUntil(DynamicInstant.platformTimeWithSecondsPrecision())
    val layout = liveText(DynamicString.constant("Seconds ").concat(since.toIntSeconds().format()))
    return Futures.immediateFuture(
      Tile.Builder().setResourcesVersion("1").setTileTimeline(Timeline.fromLayoutElement(layout)).build())
  }

  override fun onTileResourcesRequest(request: RequestBuilders.ResourcesRequest) = noResources(request)
}

/** Asks for an update of itself in every request, before it answers. All of it is one button, and it says so once that was clicked. */
class EagerTile : TileService() {
  private var asked = 0
  private var clicked = ""

  override fun onTileRequest(request: RequestBuilders.TileRequest): ListenableFuture<Tile> {
    getUpdater(this).requestUpdate(EagerTile::class.java)
    if (request.currentState.lastClickableId == "all") clicked = " clicked"
    val click = Clickable.Builder().setId("all").setOnClick(ActionBuilders.LoadAction.Builder().build()).build()
    val all = Box.Builder().setWidth(expand()).setHeight(expand()).addContent(text("Eager ${++asked}$clicked"))
      .setModifiers(Modifiers.Builder().setClickable(click).build()).build()
    return Futures.immediateFuture(
      Tile.Builder().setResourcesVersion("1").setTileTimeline(Timeline.fromLayoutElement(all)).build())
  }

  override fun onTileResourcesRequest(request: RequestBuilders.ResourcesRequest) = noResources(request)
}

/** A layout nested deeper than a renderer draws. */
class DeepTile : TileService() {
  override fun onTileRequest(request: RequestBuilders.TileRequest): ListenableFuture<Tile> {
    var layout = text("Too deep")
    repeat(40) { layout = Box.Builder().addContent(layout).build() }
    return Futures.immediateFuture(
      Tile.Builder().setResourcesVersion("1").setTileTimeline(Timeline.fromLayoutElement(layout)).build())
  }

  override fun onTileResourcesRequest(request: RequestBuilders.ResourcesRequest) = noResources(request)
}

private fun noResources(request: RequestBuilders.ResourcesRequest): ListenableFuture<ResourceBuilders.Resources> =
  Futures.immediateFuture(ResourceBuilders.Resources.Builder().setVersion(request.version).build())

private fun text(s: String): LayoutElement = Text.Builder().setText(s).setFontStyle(white()).build()

/** A text the watch keeps up to date by itself; "STATIC" is for one that cannot. */
private fun liveText(value: DynamicString): LayoutElement =
  Text.Builder().setText(StringProp.Builder("STATIC").setDynamicValue(value).build())
    .setLayoutConstraintsForDynamicText(StringLayoutConstraint.Builder("Seconds 00").build()).setFontStyle(white()).build()

private fun white() = FontStyle.Builder().setSize(sp(14f)).setColor(argb(-1)).build()
