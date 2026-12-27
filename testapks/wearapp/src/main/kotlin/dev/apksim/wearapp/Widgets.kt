package dev.apksim.wearapp

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.compose.remote.core.Operation
import androidx.compose.remote.core.RemoteComposeBuffer
import androidx.compose.remote.core.operations.DrawTextOnCircle
import androidx.compose.remote.core.operations.TextData
import androidx.compose.remote.core.operations.layout.ClickModifierOperation
import androidx.compose.remote.core.types.IntegerConstant
import androidx.compose.remote.creation.compose.action.rememberPendingIntentAction
import androidx.compose.remote.creation.compose.layout.RemoteAlignment
import androidx.compose.remote.creation.compose.layout.RemoteBox
import androidx.compose.remote.creation.compose.layout.RemoteColumn
import androidx.compose.remote.creation.compose.layout.RemoteComposable
import androidx.compose.remote.creation.compose.layout.RemoteText
import androidx.compose.remote.creation.compose.modifier.RemoteModifier
import androidx.compose.remote.creation.compose.modifier.background
import androidx.compose.remote.creation.compose.modifier.clickable
import androidx.compose.remote.creation.compose.modifier.fillMaxSize
import androidx.compose.remote.creation.compose.state.rc
import androidx.compose.remote.creation.compose.state.rs
import androidx.compose.remote.creation.compose.state.rsp
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.glance.wear.AssociateWithGlanceWearWidget
import androidx.glance.wear.GlanceWearWidget
import androidx.glance.wear.GlanceWearWidgetService
import androidx.glance.wear.WearWidgetData
import androidx.glance.wear.WearWidgetDocument
import androidx.glance.wear.core.ActiveWearWidgetHandle
import androidx.glance.wear.core.ContainerInfo
import androidx.glance.wear.core.WearWidgetParams
import androidx.glance.wear.core.WearWidgetRawContent
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** It never answers the first request, and updates itself once the asker has given up. Its service has no metadata. */
class LateWidget : GlanceWearWidget() {
  override suspend fun onAdded(context: Context, widgetHandle: ActiveWearWidgetHandle) {
    added++
  }

  override suspend fun provideWidgetData(context: Context, params: WearWidgetParams): WearWidgetData {
    if (!asked) {
      asked = true
      MainScope().launch {
        delay(12_000)
        LateWidget().triggerUpdateAll(context)
      }
      awaitCancellation()
    }
    return WearWidgetDocument(background = green) { Line("Late added $added") }
  }

  private companion object {
    @Volatile var asked = false
    @Volatile var added = 0
  }
}

@AssociateWithGlanceWearWidget(LateWidget::class)
class LateWidgetService : GlanceWearWidgetService() {
  override val widget: GlanceWearWidget = LateWidget()
}

/** Its texts say what the app was asked and told; one opens an activity, the other counts and has the widget updated. */
class CounterWidget : GlanceWearWidget() {
  override suspend fun onAdded(context: Context, widgetHandle: ActiveWearWidgetHandle) {
    events += "a"
  }

  override suspend fun onRemoved(context: Context, widgetHandle: ActiveWearWidgetHandle) {
    delay(100)  // as one that deletes its settings from a store
    events += "r"
  }

  override suspend fun provideWidgetData(context: Context, params: WearWidgetParams): WearWidgetData {
    val size = "Type ${params.containerType} ${params.widthDp.toInt()}x${params.heightDp.toInt()}"
    val told = "Widget events $events"
    val counted = "Taps $count"
    val document = WearWidgetDocument(background = green) {
      RemoteColumn(RemoteModifier.fillMaxSize(), horizontalAlignment = RemoteAlignment.CenterHorizontally) {
        Line(counted)
        Line(size)
        Line(told)
        Line("Tap", RemoteModifier.clickable(rememberPendingIntentAction { context ->
          PendingIntent.getBroadcast(context, 0, Intent(context, CounterWidgetReceiver::class.java), PendingIntent.FLAG_IMMUTABLE)
        }))
        Line("Rows", RemoteModifier.clickable(rememberPendingIntentAction { context ->
          PendingIntent.getActivity(context, 0, Intent(context, ModernActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        }))
      }
    }
    if (params.containerType == ContainerInfo.CONTAINER_TYPE_LARGE) return document
    // As some apps write one: the numbers its clicks send are all inside the first click.
    return Rewritten(document) { operations ->
      val numbers = operations.filterIsInstance<IntegerConstant>()
      operations.removeAll(numbers)
      operations.addAll(operations.indexOfFirst { it is ClickModifierOperation } + 1, numbers)
    }
  }

  companion object {
    @Volatile var count = 0
    @Volatile var events = ""
  }
}

/** Its document has an operation, text on a circle, that AndroidX's player refuses in a Glance Wear document. */
class RefusedWidget : GlanceWearWidget() {
  override suspend fun provideWidgetData(context: Context, params: WearWidgetParams): WearWidgetData =
    Rewritten(WearWidgetDocument(background = green) { Line("Refused") }) { operations ->
      val text = operations.filterIsInstance<TextData>().first().mTextId
      operations += DrawTextOnCircle(
        text, 0f, 0f, 1f, 0f, 0f, DrawTextOnCircle.Alignment.CENTER, DrawTextOnCircle.Placement.OUTSIDE)
    }
}

@AssociateWithGlanceWearWidget(RefusedWidget::class)
class RefusedWidgetService : GlanceWearWidgetService() {
  override val widget: GlanceWearWidget = RefusedWidget()
}

/** What Glance has no way to write: [data]'s document after [edit] has changed its operations. */
@SuppressLint("RestrictedApi")
private class Rewritten(val data: WearWidgetData, val edit: (MutableList<Operation>) -> Unit) : WearWidgetData {
  override suspend fun captureRawContent(context: Context, params: WearWidgetParams, isInspectionMode: Boolean): WearWidgetRawContent {
    val content = data.captureRawContent(context, params, isInspectionMode)
    val operations = ArrayList<Operation>()
    RemoteComposeBuffer.fromInputStream(content.rcDocument.inputStream()).inflateFromBuffer(operations)
    edit(operations)
    val written = RemoteComposeBuffer().buffer
    operations.forEach { it.write(written) }
    return WearWidgetRawContent(written.buffer.copyOf(written.size), content.extras)
  }
}

@RemoteComposable
@Composable
private fun Line(text: String, modifier: RemoteModifier = RemoteModifier) {
  RemoteText(text.rs, modifier, color = Color.White.rc, fontSize = 12.rsp, maxLines = 1)
}

private val green: @RemoteComposable @Composable () -> Unit = {
  RemoteBox(RemoteModifier.fillMaxSize().background(Color(0xFF006000).rc))
}

class CounterWidgetReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    CounterWidget.count++
    val pending = goAsync()
    MainScope().launch {
      try {
        CounterWidget().triggerUpdateAll(context)
      } finally {
        pending.finish()
      }
    }
  }
}

@AssociateWithGlanceWearWidget(CounterWidget::class)
class CounterWidgetService : GlanceWearWidgetService() {
  override val widget: GlanceWearWidget = CounterWidget()
}
