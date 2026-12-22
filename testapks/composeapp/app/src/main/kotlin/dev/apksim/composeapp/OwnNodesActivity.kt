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
 * (scripts/ui-inspect-check.py).
 */
class OwnNodesActivity : Activity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    setContentView(ChartView(this))
  }
}

private class ChartView(context: Context) : View(context) {
  private val bars = listOf(7, -2)

  private val provider = object : AccessibilityNodeProvider() {
    override fun createAccessibilityNodeInfo(virtualViewId: Int): AccessibilityNodeInfo? {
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
