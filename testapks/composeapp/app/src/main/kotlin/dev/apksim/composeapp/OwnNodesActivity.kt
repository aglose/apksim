package dev.apksim.composeapp

import android.app.Activity
import android.content.Context
import android.graphics.Rect
import android.os.Bundle
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityNodeProvider

/**
 * apksim://own-nodes: a chart whose bars are nodes of its own accessibility provider, one with a negative id
 * (scripts/ui-inspect-check.py). ?bars=none: the chart is empty. ?bars=broken: reading any of its nodes throws.
 */
class OwnNodesActivity : Activity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    setContentView(ChartView(this, intent.data?.getQueryParameter("bars")))
  }
}

private class ChartView(context: Context, private val which: String?) : View(context) {
  private val bars = if (which == "none") emptyList() else listOf(7, -2)

  private val provider = object : AccessibilityNodeProvider() {
    override fun createAccessibilityNodeInfo(virtualViewId: Int): AccessibilityNodeInfo? {
      check(which != "broken") { "a chart with broken nodes" }
      if (virtualViewId == HOST_VIEW_ID) {
        return AccessibilityNodeInfo.obtain(this@ChartView).also { info ->
          onInitializeAccessibilityNodeInfo(info)
          bars.forEach { info.addChild(this@ChartView, it) }
        }
      }
      val i = bars.indexOf(virtualViewId)
      if (i < 0) return null
      return AccessibilityNodeInfo.obtain(this@ChartView, virtualViewId).apply {
        text = "bar ${i + 1}"
        setParent(this@ChartView)
        setBoundsInScreen(Rect(100 + 200 * i, 400, 200 + 200 * i, 800))
        isVisibleToUser = true
      }
    }
  }

  override fun getAccessibilityNodeProvider(): AccessibilityNodeProvider = provider
}
